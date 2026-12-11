namespace ItemOrganizer.Api;

public sealed class ObservedPhotoStorage(
    AzureBlobPhotoStorage storage, OperationalTelemetry telemetry) : IPhotoStorage
{
    public Task UploadAsync(string blobName, Stream content, string contentType, CancellationToken cancellationToken) =>
        telemetry.DependencyAsync(DependencyOperation.PhotoUpload,
            () => storage.UploadAsync(blobName, content, contentType, cancellationToken));

    public Task<Uri> CreateReadUriAsync(string blobName, TimeSpan lifetime, CancellationToken cancellationToken) =>
        telemetry.DependencyAsync(DependencyOperation.PhotoReadUrl,
            () => storage.CreateReadUriAsync(blobName, lifetime, cancellationToken));

    public Task<byte[]> DownloadAsync(string blobName, CancellationToken cancellationToken) =>
        telemetry.DependencyAsync(DependencyOperation.PhotoDownload,
            () => storage.DownloadAsync(blobName, cancellationToken));

    public Task DeleteIfExistsAsync(string blobName, CancellationToken cancellationToken) =>
        telemetry.DependencyAsync(DependencyOperation.PhotoDelete,
            () => storage.DeleteIfExistsAsync(blobName, cancellationToken));
}

public sealed class ObservedAnalysisQueue(
    AzureStorageAnalysisQueue queue, OperationalTelemetry telemetry) : IAnalysisQueue
{
    public Task EnqueueAsync(Guid analysisId, CancellationToken cancellationToken) =>
        telemetry.DependencyAsync(DependencyOperation.QueueEnqueue,
            () => queue.EnqueueAsync(analysisId, cancellationToken));

    public Task<AnalysisQueueMessage?> ReceiveAsync(CancellationToken cancellationToken) =>
        telemetry.DependencyAsync(DependencyOperation.QueueReceive,
            () => queue.ReceiveAsync(cancellationToken));

    public Task CompleteAsync(AnalysisQueueMessage message, CancellationToken cancellationToken) =>
        telemetry.DependencyAsync(DependencyOperation.QueueComplete,
            () => queue.CompleteAsync(message, cancellationToken));

    public Task RetryAsync(AnalysisQueueMessage message, TimeSpan delay, CancellationToken cancellationToken) =>
        telemetry.DependencyAsync(DependencyOperation.QueueRetry,
            () => queue.RetryAsync(message, delay, cancellationToken));

    public Task DeadLetterAsync(AnalysisQueueMessage message, CancellationToken cancellationToken) =>
        telemetry.DependencyAsync(DependencyOperation.QueueDeadLetter,
            () => queue.DeadLetterAsync(message, cancellationToken));
}

public sealed class ObservedAnalysisProvider(
    IAnalysisProvider provider, OperationalTelemetry telemetry) : IAnalysisProvider
{
    public Task<AnalysisProviderResult> AnalyzeAsync(
        AnalysisProviderRequest request, CancellationToken cancellationToken) =>
        telemetry.DependencyAsync(DependencyOperation.Analysis,
            () => provider.AnalyzeAsync(request, cancellationToken));
}
