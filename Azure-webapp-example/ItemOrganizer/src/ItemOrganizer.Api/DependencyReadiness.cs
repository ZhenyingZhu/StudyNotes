using Azure.Storage.Blobs;
using Azure.Storage.Queues;
using ItemOrganizer.Infrastructure;
using Microsoft.EntityFrameworkCore;

namespace ItemOrganizer.Api;

public interface IDependencyReadiness
{
    Task<bool> IsReadyAsync(CancellationToken cancellationToken);
}

public sealed class DependencyReadiness(
    ItemOrganizerDbContext database,
    BlobServiceClient blobs,
    QueueServiceClient queues,
    IServiceProvider services,
    IConfiguration configuration,
    OperationalTelemetry telemetry,
    ILogger<DependencyReadiness> logger) : IDependencyReadiness
{
    public async Task<bool> IsReadyAsync(CancellationToken cancellationToken)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(5));
        try
        {
            await telemetry.DependencyAsync(DependencyOperation.DatabaseReady, async () =>
            {
                if (!await database.Database.CanConnectAsync(timeout.Token))
                {
                    throw new InvalidOperationException("Database readiness failed.");
                }
            });
            await telemetry.DependencyAsync(DependencyOperation.BlobReady, async () =>
            {
                if (string.IsNullOrWhiteSpace(configuration["PhotoStorage:ServiceUri"]))
                {
                    await blobs.GetPropertiesAsync(timeout.Token);
                }
                else
                {
                    await blobs.GetBlobContainerClient(
                        configuration["PhotoStorage:ContainerName"] ?? "photos")
                        .GetPropertiesAsync(cancellationToken: timeout.Token);
                }
            });
            await telemetry.DependencyAsync(DependencyOperation.QueueReady, async () =>
            {
                if (string.IsNullOrWhiteSpace(configuration["Analysis:QueueServiceUri"]))
                {
                    await queues.GetPropertiesAsync(timeout.Token);
                }
                else
                {
                    foreach (var name in new[]
                    {
                        configuration["Analysis:QueueName"] ?? "item-organizer-analyses",
                        configuration["Analysis:DeadLetterQueueName"] ?? "item-organizer-analyses-deadletter"
                    })
                    {
                        await queues.GetQueueClient(name).GetPropertiesAsync(timeout.Token);
                    }
                }
            });
            if (string.Equals(configuration["Analysis:Provider"]?.Trim(), "azure-openai", StringComparison.OrdinalIgnoreCase))
            {
                await telemetry.DependencyAsync(DependencyOperation.AiReady,
                    () => services.GetRequiredService<AzureOpenAiAnalysisProvider>().CheckReadinessAsync(timeout.Token));
            }
            return true;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception exception)
        {
            logger.LogWarning(
                "Dependency readiness failed ({FailureType}).",
                exception.GetType().Name);
            return false;
        }
    }
}
