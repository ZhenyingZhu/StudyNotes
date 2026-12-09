using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Azure.Core;
using ItemOrganizer.Api;
using ItemOrganizer.Infrastructure;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;

namespace ItemOrganizer.Api.Tests;

public sealed class AzureOpenAiAnalysisProviderTests(ApiFactory factory)
    : IClassFixture<ApiFactory>
{
    [Fact]
    public async Task Sends_private_photo_and_parses_structured_output()
    {
        var storage = new FakePhotoStorage();
        storage.Seed("photos/test", [1, 2, 3], "image/png");
        var handler = new RecordingHandler(
            HttpStatusCode.OK,
            CreateResponsePayload());
        var provider = CreateProvider(
            storage,
            handler,
            includeApiKey: true);

        var result = await provider.AnalyzeAsync(
            CreateRequest(),
            CancellationToken.None);

        var item = Assert.Single(result.Items);
        Assert.Equal("USB-C \u6570\u636e\u7ebf", item.Name);
        Assert.Equal("\u9ed1\u8272\u7f16\u7ec7 USB-C \u6570\u636e\u7ebf", item.Description);
        Assert.Equal("test-key", handler.ApiKey);
        Assert.Null(handler.Authorization);
        Assert.Equal(
            "https://example.openai.azure.com/openai/v1/responses",
            handler.RequestUri?.ToString());
        using var request = JsonDocument.Parse(
            Assert.IsType<string>(handler.RequestBody));
        Assert.Equal(
            "gpt-5.4-mini",
            request.RootElement.GetProperty("model").GetString());
        var imageUrl = request.RootElement
            .GetProperty("input")[1]
            .GetProperty("content")[1]
            .GetProperty("image_url")
            .GetString();
        Assert.Equal("data:image/png;base64,AQID", imageUrl);
        Assert.True(request.RootElement
            .GetProperty("text")
            .GetProperty("format")
            .GetProperty("strict")
            .GetBoolean());
        var systemPrompt = request.RootElement
            .GetProperty("input")[0].GetProperty("content")[0]
            .GetProperty("text").GetString();
        Assert.Contains("name and description in Chinese", systemPrompt);
        Assert.Contains("regardless of the language", systemPrompt);
        Assert.Contains("brand names, model numbers", systemPrompt);
        var itemSchema = request.RootElement.GetProperty("text")
            .GetProperty("format").GetProperty("schema")
            .GetProperty("properties").GetProperty("items").GetProperty("items");
        foreach (var field in new[] { "name", "description" })
        {
            Assert.Contains(
                itemSchema.GetProperty("required").EnumerateArray(),
                value => value.GetString() == field);
            var property = itemSchema.GetProperty("properties").GetProperty(field);
            Assert.Equal("string", property.GetProperty("type").GetString());
            Assert.Equal(1, property.GetProperty("minLength").GetInt32());
            Assert.Contains("Chinese", property.GetProperty("description").GetString());
        }
    }

    [Theory]
    [InlineData("name", null)]
    [InlineData("name", "")]
    [InlineData("name", "   ")]
    [InlineData("name", "USB-C cable")]
    [InlineData("description", null)]
    [InlineData("description", "")]
    [InlineData("description", "   ")]
    [InlineData("description", "Black braided cable")]
    public async Task Missing_or_non_Chinese_item_text_is_rejected(
        string field,
        string? value)
    {
        var envelope = JsonNode.Parse(CreateResponsePayload())!.AsObject();
        var output = JsonNode.Parse(
            envelope["output_text"]!.GetValue<string>())!.AsObject();
        output["items"]![0]![field] = value;
        envelope["output_text"] = output.ToJsonString();
        var storage = new FakePhotoStorage();
        storage.Seed("photos/test", [1], "image/png");
        var provider = CreateProvider(
            storage,
            new RecordingHandler(HttpStatusCode.OK, envelope.ToJsonString()),
            includeApiKey: true);

        var exception = await Assert.ThrowsAsync<AnalysisProviderInvalidOutputException>(
            () => provider.AnalyzeAsync(CreateRequest(), CancellationToken.None));

        Assert.Equal(
            "Azure OpenAI returned malformed structured output.",
            exception.Message);
    }

    [Theory]
    [InlineData("name", 201)]
    [InlineData("description", 1_001)]
    public async Task Overlong_Chinese_item_text_is_rejected(string field, int length)
    {
        var envelope = JsonNode.Parse(CreateResponsePayload())!.AsObject();
        var output = JsonNode.Parse(
            envelope["output_text"]!.GetValue<string>())!.AsObject();
        output["items"]![0]![field] = new string('\u4e00', length);
        envelope["output_text"] = output.ToJsonString();
        var storage = new FakePhotoStorage();
        storage.Seed("photos/test", [1], "image/png");
        var provider = CreateProvider(
            storage,
            new RecordingHandler(HttpStatusCode.OK, envelope.ToJsonString()),
            includeApiKey: true);

        await Assert.ThrowsAsync<AnalysisProviderInvalidOutputException>(
            () => provider.AnalyzeAsync(CreateRequest(), CancellationToken.None));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Chinese_detections_survive_review_and_allow_user_corrections(
        bool editInEnglish)
    {
        using var client = factory.CreateClient();
        client.DefaultRequestHeaders.Add("X-Test-Tenant", ApiFactory.TenantId.ToString());
        client.DefaultRequestHeaders.Add("X-Test-Owner", ApiFactory.OwnerId.ToString());
        client.DefaultRequestHeaders.Add(
            "X-Test-Scope",
            "ItemOrganizer.Read ItemOrganizer.Write ItemOrganizer.Analyze");
        using var upload = new MultipartFormDataContent();
        using var file = new ByteArrayContent(
            factory.PhotoStorage.Photos["private/photo.webp"].Content);
        file.Headers.ContentType = new MediaTypeHeaderValue("image/png");
        upload.Add(file, "file", "inventory.png");
        var uploaded = await client.PostAsync("/api/v1/photos", upload);
        uploaded.EnsureSuccessStatusCode();
        using var photo = await uploaded.Content.ReadFromJsonAsync<JsonDocument>();
        var photoId = photo!.RootElement.GetProperty("id").GetGuid();
        var started = await client.PostAsync($"/api/v1/photos/{photoId}/analyses", null);
        Assert.Equal(HttpStatusCode.Accepted, started.StatusCode);
        using var queued = await started.Content.ReadFromJsonAsync<JsonDocument>();
        var analysisId = queued!.RootElement.GetProperty("id").GetGuid();

        using (var scope = factory.Services.CreateScope())
        {
            var dbContext = scope.ServiceProvider.GetRequiredService<ItemOrganizerDbContext>();
            var analysis = await dbContext.Analyses.SingleAsync(row => row.Id == analysisId);
            var request = CreateRequest() with
            {
                PhotoId = photoId,
                PromptVersion = analysis.PromptVersion,
                SchemaVersion = analysis.SchemaVersion,
                Model = analysis.Model
            };
            var provider = CreateProvider(
                factory.PhotoStorage,
                new RecordingHandler(HttpStatusCode.OK, CreateResponsePayload(request)),
                includeApiKey: true);
            var processor = new AnalysisProcessor(
                dbContext,
                provider,
                new AnalysisResultPersistence(dbContext),
                NullLogger<AnalysisProcessor>.Instance);

            var processed = await processor.ProcessAsync(
                analysisId, "chinese-review", CancellationToken.None);

            Assert.Equal(AnalysisProcessingDisposition.Complete, processed.Disposition);
            Assert.False(await dbContext.Items.AnyAsync(item => item.AnalysisId == analysisId));
        }

        using var review = await client.GetFromJsonAsync<JsonDocument>(
            $"/api/v1/analyses/{analysisId}");
        var detection = Assert.Single(review!.RootElement.GetProperty("detections").EnumerateArray());
        const string chineseName = "USB-C \u6570\u636e\u7ebf";
        const string chineseDescription = "\u9ed1\u8272\u7f16\u7ec7 USB-C \u6570\u636e\u7ebf";
        Assert.Equal(chineseName, detection.GetProperty("name").GetString());
        Assert.Equal(chineseDescription, detection.GetProperty("description").GetString());
        var reviewedName = editInEnglish ? "USB-C cable" : chineseName;
        var reviewedDescription = editInEnglish ? "User corrected cable" : chineseDescription;
        var confirmed = await client.PostAsJsonAsync(
            $"/api/v1/analyses/{analysisId}/confirm",
            new
            {
                detections = new[]
                {
                    new
                    {
                        id = detection.GetProperty("id").GetGuid(),
                        accepted = true,
                        name = reviewedName,
                        description = reviewedDescription,
                        category = "Electronics",
                        quantity = 1,
                        containerId = (Guid?)null,
                        boundingBox = (object?)null
                    }
                }
            });
        Assert.Equal(HttpStatusCode.OK, confirmed.StatusCode);

        using var assertScope = factory.Services.CreateScope();
        var assertContext = assertScope.ServiceProvider.GetRequiredService<ItemOrganizerDbContext>();
        var item = await assertContext.Items.SingleAsync(row => row.AnalysisId == analysisId);
        using var inventory = await client.GetFromJsonAsync<JsonDocument>($"/api/v1/items/{item.Id}");
        Assert.Equal(reviewedName, inventory!.RootElement.GetProperty("name").GetString());
        Assert.Equal(reviewedDescription, inventory.RootElement.GetProperty("description").GetString());
        var original = await assertContext.AnalysisDetections.SingleAsync(
            row => row.AnalysisId == analysisId);
        Assert.Equal(chineseName, original.Name);
        Assert.Equal(chineseDescription, original.Description);
    }

    [Fact]
    public async Task Bounding_box_schema_uses_provider_compatible_numeric_bounds()
    {
        var storage = new FakePhotoStorage();
        storage.Seed("photos/test", [1], "image/png");
        var handler = new RecordingHandler(
            HttpStatusCode.OK,
            CreateResponsePayload());
        var provider = CreateProvider(storage, handler, includeApiKey: true);

        await provider.AnalyzeAsync(CreateRequest(), CancellationToken.None);

        using var request = JsonDocument.Parse(
            Assert.IsType<string>(handler.RequestBody));
        var coordinates = request.RootElement
            .GetProperty("text").GetProperty("format").GetProperty("schema")
            .GetProperty("properties").GetProperty("items").GetProperty("items")
            .GetProperty("properties").GetProperty("boundingBox")
            .GetProperty("properties");
        foreach (var coordinate in coordinates.EnumerateObject())
        {
            Assert.Equal(0, coordinate.Value.GetProperty("minimum").GetDouble());
            Assert.Equal(1, coordinate.Value.GetProperty("maximum").GetDouble());
        }
    }

    [Fact]
    public async Task Uses_bearer_token_when_api_key_is_absent()
    {
        var storage = new FakePhotoStorage();
        storage.Seed("photos/test", [1], "image/png");
        var handler = new RecordingHandler(
            HttpStatusCode.OK,
            CreateResponsePayload());
        var provider = CreateProvider(
            storage,
            handler,
            includeApiKey: false);

        await provider.AnalyzeAsync(
            CreateRequest(),
            CancellationToken.None);

        Assert.Equal("Bearer test-token", handler.Authorization);
        Assert.Null(handler.ApiKey);
    }

    [Fact]
    public async Task Throttling_is_a_transient_failure()
    {
        var storage = new FakePhotoStorage();
        storage.Seed("photos/test", [1], "image/png");
        var provider = CreateProvider(
            storage,
            new RecordingHandler(
                HttpStatusCode.TooManyRequests,
                """{"error":{"message":"throttled"}}"""),
            includeApiKey: true);

        await Assert.ThrowsAsync<AnalysisProviderTransientException>(
            () => provider.AnalyzeAsync(
                CreateRequest(),
                CancellationToken.None));
    }

    [Fact]
    public async Task Malformed_output_is_rejected_without_raw_payload()
    {
        var storage = new FakePhotoStorage();
        storage.Seed("photos/test", [1], "image/png");
        var provider = CreateProvider(
            storage,
            new RecordingHandler(
                HttpStatusCode.OK,
                """{"output_text":"not-json"}"""),
            includeApiKey: true);

        var exception =
            await Assert.ThrowsAsync<AnalysisProviderInvalidOutputException>(
                () => provider.AnalyzeAsync(
                    CreateRequest(),
                    CancellationToken.None));

        Assert.DoesNotContain("not-json", exception.Message);
    }

    [Theory]
    [InlineData(0.1, 0.2, 0.3, 0.4)]
    [InlineData(0.25, 0.5, 0.75, 0.5)]
    public async Task Valid_bounding_boxes_are_preserved(
        decimal x, decimal y, decimal width, decimal height)
    {
        var result = await AnalyzeBoundingBoxAsync(new
        {
            x,
            y,
            width,
            height
        });

        var box = Assert.Single(result.Items).BoundingBox;
        Assert.NotNull(box);
        Assert.Equal(x, box.X);
        Assert.Equal(y, box.Y);
        Assert.Equal(width, box.Width);
        Assert.Equal(height, box.Height);
        Assert.Empty(result.Warnings);
    }

    [Theory]
    [InlineData(0.8, 0.2, 0.3, 0.4)]
    [InlineData(0.1, 0.8, 0.3, 0.4)]
    [InlineData(-0.1, 0.2, 0.3, 0.4)]
    [InlineData(0.1, 0.2, 0, 0.4)]
    [InlineData(0.1, 0.2, 0.3, 0)]
    [InlineData(0.1, 0.2, 0.3, -0.4)]
    public async Task Invalid_bounding_boxes_preserve_detections_with_a_warning(
        decimal x, decimal y, decimal width, decimal height)
    {
        var result = await AnalyzeBoundingBoxAsync(new
        {
            x,
            y,
            width,
            height
        });

        var item = Assert.Single(result.Items);
        Assert.Equal("USB-C \u6570\u636e\u7ebf", item.Name);
        Assert.Null(item.BoundingBox);
        Assert.Contains("invalid bounding box", Assert.Single(result.Warnings));
    }

    [Fact]
    public async Task Null_bounding_box_does_not_add_a_warning()
    {
        var result = await AnalyzeBoundingBoxAsync(null);

        Assert.Null(Assert.Single(result.Items).BoundingBox);
        Assert.Empty(result.Warnings);
    }

    [Fact]
    public async Task Malformed_bounding_box_is_still_rejected()
    {
        await Assert.ThrowsAsync<AnalysisProviderInvalidOutputException>(
            () => AnalyzeBoundingBoxAsync(new
            {
                x = "not-a-number",
                y = 0.2m,
                width = 0.3m,
                height = 0.4m
            }));
    }

    private static async Task<AnalysisProviderResult> AnalyzeBoundingBoxAsync(
        object? boundingBox)
    {
        var envelope = JsonNode.Parse(CreateResponsePayload())!.AsObject();
        var output = JsonNode.Parse(
            envelope["output_text"]!.GetValue<string>())!.AsObject();
        output["items"]![0]!["boundingBox"] =
            JsonSerializer.SerializeToNode(boundingBox);
        envelope["output_text"] = output.ToJsonString();
        var storage = new FakePhotoStorage();
        storage.Seed("photos/test", [1, 2, 3], "image/png");
        var provider = CreateProvider(
            storage,
            new RecordingHandler(HttpStatusCode.OK, envelope.ToJsonString()),
            includeApiKey: true);

        return await provider.AnalyzeAsync(
            CreateRequest(),
            CancellationToken.None);
    }

    private static AzureOpenAiAnalysisProvider CreateProvider(
        FakePhotoStorage storage,
        HttpMessageHandler handler,
        bool includeApiKey)
    {
        var values = new Dictionary<string, string?>
        {
            ["AzureOpenAI:Endpoint"] =
                "https://example.openai.azure.com/"
        };
        if (includeApiKey)
        {
            values["AzureOpenAI:ApiKey"] = "test-key";
        }

        var configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(values)
            .Build();
        return new AzureOpenAiAnalysisProvider(
            new HttpClient(handler),
            storage,
            configuration,
            new TestCredential());
    }

    private static AnalysisProviderRequest CreateRequest()
    {
        return new(
            Guid.Parse("10000000-0000-0000-0000-000000000001"),
            Guid.Parse("20000000-0000-0000-0000-000000000001"),
            "photos/test",
            "image/png",
            "2026-12-08.zh-1",
            "item-organizer.analysis-result.v1",
            "gpt-5.4-mini",
            [
                new(
                    Guid.Parse("30000000-0000-0000-0000-000000000001"),
                    "Cables",
                    "Cable storage",
                    "Office",
                    ["electronics"])
            ]);
    }

    private static string CreateResponsePayload(AnalysisProviderRequest? request = null)
    {
        request ??= CreateRequest();
        var output = JsonSerializer.Serialize(new
        {
            schemaVersion = request.SchemaVersion,
            photoId = request.PhotoId,
            promptVersion = request.PromptVersion,
            model = request.Model,
            items = new[]
            {
                new
                {
                    name = "USB-C \u6570\u636e\u7ebf",
                    description = "\u9ed1\u8272\u7f16\u7ec7 USB-C \u6570\u636e\u7ebf",
                    category = "Electronics",
                    quantity = 1,
                    confidence = 0.93m,
                    suggestedContainerId =
                        "30000000-0000-0000-0000-000000000001",
                    suggestedContainerReason =
                        "The container is intended for cables."
                }
            },
            warnings = Array.Empty<string>()
        });
        return JsonSerializer.Serialize(new
        {
            output_text = output
        });
    }

    private sealed class RecordingHandler(
        HttpStatusCode statusCode,
        string responseBody) : HttpMessageHandler
    {
        public Uri? RequestUri { get; private set; }

        public string? RequestBody { get; private set; }

        public string? ApiKey { get; private set; }

        public string? Authorization { get; private set; }

        protected override async Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            RequestUri = request.RequestUri;
            RequestBody = request.Content is null
                ? null
                : await request.Content.ReadAsStringAsync(cancellationToken);
            ApiKey = request.Headers.TryGetValues(
                "api-key",
                out var values)
                ? values.Single()
                : null;
            Authorization = request.Headers.Authorization?.ToString();
            return new HttpResponseMessage(statusCode)
            {
                Content = new StringContent(
                    responseBody,
                    Encoding.UTF8,
                    "application/json")
            };
        }
    }

    private sealed class TestCredential : TokenCredential
    {
        public override AccessToken GetToken(
            TokenRequestContext requestContext,
            CancellationToken cancellationToken)
        {
            return CreateToken();
        }

        public override ValueTask<AccessToken> GetTokenAsync(
            TokenRequestContext requestContext,
            CancellationToken cancellationToken)
        {
            return ValueTask.FromResult(CreateToken());
        }

        private static AccessToken CreateToken() =>
            new(
                "test-token",
                DateTimeOffset.UtcNow.AddMinutes(5));
    }
}
