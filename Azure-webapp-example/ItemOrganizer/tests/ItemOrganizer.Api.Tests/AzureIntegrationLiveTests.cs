using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;

namespace ItemOrganizer.Api.Tests;

public sealed class AzureIntegrationLiveTests
{
    [AzureIntegrationFact]
    [Trait("Category", "LiveAzureIntegration")]
    public async Task Deployed_Entra_scope_and_owner_boundaries_hold()
    {
        using var owner = Client("ITEMORGANIZER_LIVE_ALL_SCOPES_TOKEN");
        using var other = Client("ITEMORGANIZER_LIVE_OTHER_OWNER_TOKEN");
        using var read = Client("ITEMORGANIZER_LIVE_READ_TOKEN");
        using var write = Client("ITEMORGANIZER_LIVE_WRITE_TOKEN");
        using var analyze = Client("ITEMORGANIZER_LIVE_ANALYZE_TOKEN");
        using var anonymous = Client(null);
        Assert.Equal(HttpStatusCode.OK, (await owner.GetAsync("/api/v1/health/ready")).StatusCode);
        Assert.Equal(HttpStatusCode.Unauthorized, (await anonymous.GetAsync("/api/v1/containers")).StatusCode);
        Assert.Equal(HttpStatusCode.OK, (await read.GetAsync("/api/v1/containers")).StatusCode);
        Assert.Equal(HttpStatusCode.Forbidden, (await write.GetAsync("/api/v1/containers")).StatusCode);
        Assert.Equal(HttpStatusCode.Forbidden, (await analyze.GetAsync("/api/v1/containers")).StatusCode);
        Assert.Equal(HttpStatusCode.Forbidden, (await read.PostAsJsonAsync("/api/v1/containers",
            new { name = "not-created-with-read-scope" })).StatusCode);
        var creation = await owner.PostAsJsonAsync("/api/v1/containers",
            new { name = $"milestone9-fixture-{Guid.NewGuid():N}", labels = Array.Empty<string>() });
        Assert.Equal(HttpStatusCode.Created, creation.StatusCode);
        using var document = await creation.Content.ReadFromJsonAsync<JsonDocument>();
        var id = document!.RootElement.GetProperty("id").GetGuid();
        try
        {
            Assert.Equal(HttpStatusCode.OK, (await owner.GetAsync($"/api/v1/containers/{id}")).StatusCode);
            Assert.Equal(HttpStatusCode.NotFound, (await other.GetAsync($"/api/v1/containers/{id}")).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden,
                (await write.PostAsync($"/api/v1/containers/{id}/photo-analyses", null)).StatusCode);
            Assert.Equal(HttpStatusCode.Forbidden,
                (await analyze.PostAsync($"/api/v1/containers/{id}/photo-analyses", null)).StatusCode);
        }
        finally
        {
            using var deletion = new HttpRequestMessage(HttpMethod.Delete, $"/api/v1/containers/{id}");
            deletion.Headers.IfMatch.Add(creation.Headers.ETag
                ?? throw new InvalidOperationException("The created fixture did not have an ETag."));
            var deleted = await owner.SendAsync(deletion);
            Assert.Equal(HttpStatusCode.NoContent, deleted.StatusCode);
        }
    }

    private static HttpClient Client(string? tokenSetting)
    {
        var address = Environment.GetEnvironmentVariable("ITEMORGANIZER_LIVE_API_BASE_URL");
        if (!Uri.TryCreate(address, UriKind.Absolute, out var uri)
            || uri.Scheme != Uri.UriSchemeHttps
            || !string.IsNullOrEmpty(uri.UserInfo)
            || !string.IsNullOrEmpty(uri.Query)
            || !string.IsNullOrEmpty(uri.Fragment)
            || uri.AbsolutePath != "/")
        {
            throw new InvalidOperationException("ITEMORGANIZER_LIVE_API_BASE_URL must be an HTTPS API root.");
        }
        var client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false })
        {
            BaseAddress = uri,
            Timeout = TimeSpan.FromSeconds(30)
        };
        if (tokenSetting is not null)
        {
            var token = Environment.GetEnvironmentVariable(tokenSetting);
            if (string.IsNullOrWhiteSpace(token))
            {
                client.Dispose();
                throw new InvalidOperationException($"{tokenSetting} is required.");
            }
            client.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token);
        }
        return client;
    }

    private sealed class AzureIntegrationFactAttribute : FactAttribute
    {
        public AzureIntegrationFactAttribute()
        {
            if (Environment.GetEnvironmentVariable("ITEMORGANIZER_LIVE_AZURE_TESTS") != "1")
            {
                Skip = "Set ITEMORGANIZER_LIVE_AZURE_TESTS=1 for explicit non-production Azure acceptance.";
            }
        }
    }
}
