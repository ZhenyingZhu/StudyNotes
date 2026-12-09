using Azure.Identity;
using ItemOrganizer.Api;
using Microsoft.Extensions.Configuration;
using SkiaSharp;

namespace ItemOrganizer.Api.Tests;

public sealed class AzureOpenAiLiveTests
{
    [LiveAzureAiFact]
    [Trait("Category", "LiveAzure")]
    public async Task Live_provider_identifies_English_labeled_item_in_Chinese()
    {
        var configuration = new ConfigurationBuilder()
            .AddEnvironmentVariables()
            .Build();
        Assert.False(
            string.IsNullOrWhiteSpace(configuration["AzureOpenAI:Endpoint"]),
            "AzureOpenAI__Endpoint is required for live tests.");
        var model = configuration["Analysis:Model"]
            ?? throw new InvalidOperationException(
                "Analysis__Model must select the live vision deployment.");
        Assert.False(
            string.IsNullOrWhiteSpace(model),
            "Analysis__Model must select the live vision deployment.");
        var storage = new FakePhotoStorage();
        storage.Seed("live-test/box.png", CreateLabeledBox(), "image/png");
        using var httpClient = new HttpClient
        {
            Timeout = TimeSpan.FromMinutes(2)
        };
        var provider = new AzureOpenAiAnalysisProvider(
            httpClient, storage, configuration, new DefaultAzureCredential());
        var photoId = Guid.NewGuid();

        var result = await provider.AnalyzeAsync(
            new(
                Guid.NewGuid(),
                photoId,
                "live-test/box.png",
                "image/png",
                "2026-12-08.zh-1",
                "item-organizer.analysis-result.v1",
                model,
                []),
            CancellationToken.None);

        Assert.Equal(photoId, result.PhotoId);
        Assert.NotEmpty(result.Items);
        Assert.All(result.Items, item =>
        {
            Assert.False(string.IsNullOrWhiteSpace(item.Name));
            Assert.False(string.IsNullOrWhiteSpace(item.Description));
        });
        Assert.True(
            result.Items.Any(item =>
                $"{item.Name} {item.Description}".Contains("ACME", StringComparison.OrdinalIgnoreCase)
                || $"{item.Name} {item.Description}".Contains("X100", StringComparison.OrdinalIgnoreCase)),
            "The Chinese output must retain the visible brand or model identifier.");
    }

    private static byte[] CreateLabeledBox()
    {
        using var bitmap = new SKBitmap(640, 480);
        using var canvas = new SKCanvas(bitmap);
        canvas.Clear(SKColors.White);
        using var box = new SKPaint { Color = SKColors.BurlyWood };
        canvas.DrawRect(100, 100, 440, 280, box);
        using var ink = new SKPaint
        {
            Color = SKColors.Black,
            IsAntialias = true
        };
        // The container's native Skia build does not resolve system font families.
        using var typeface = SKTypeface.FromFile(
            "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf");
        using var font = new SKFont(typeface, 44);
        Assert.True(font.ContainsGlyphs("ACME X100"), "The live-test font must render the label.");
        canvas.DrawText("ACME X100", 170, 230, SKTextAlign.Left, font, ink);
        using var image = SKImage.FromBitmap(bitmap);
        using var data = image.Encode(SKEncodedImageFormat.Png, 100);
        return data.ToArray();
    }

    private sealed class LiveAzureAiFactAttribute : FactAttribute
    {
        public LiveAzureAiFactAttribute()
        {
            if (Environment.GetEnvironmentVariable("ITEMORGANIZER_LIVE_AI_TESTS") != "1")
            {
                Skip = "Set ITEMORGANIZER_LIVE_AI_TESTS=1 to allow paid live Azure calls.";
            }
        }
    }
}
