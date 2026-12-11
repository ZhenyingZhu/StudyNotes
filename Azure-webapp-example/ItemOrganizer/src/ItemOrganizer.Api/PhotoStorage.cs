using Azure.Storage.Blobs;
using Azure.Storage.Blobs.Models;
using Azure.Storage.Sas;

namespace ItemOrganizer.Api;

public interface IPhotoStorage
{
    Task UploadAsync(
        string blobName,
        Stream content,
        string contentType,
        CancellationToken cancellationToken);

    Task<Uri> CreateReadUriAsync(
        string blobName,
        TimeSpan lifetime,
        CancellationToken cancellationToken);

    Task<byte[]> DownloadAsync(
        string blobName,
        CancellationToken cancellationToken);

    Task DeleteIfExistsAsync(
        string blobName,
        CancellationToken cancellationToken);
}

public sealed class AzureBlobPhotoStorage(
    BlobServiceClient serviceClient,
    IConfiguration configuration) : IPhotoStorage
{
    private readonly BlobContainerClient _container =
        serviceClient.GetBlobContainerClient(
            configuration["PhotoStorage:ContainerName"] ?? "photos");

    public async Task UploadAsync(
        string blobName,
        Stream content,
        string contentType,
        CancellationToken cancellationToken)
    {
        await EnsureContainerAsync(cancellationToken);
        await _container.GetBlobClient(blobName).UploadAsync(
            content,
            new BlobUploadOptions
            {
                HttpHeaders = new BlobHttpHeaders
                {
                    ContentType = contentType,
                    CacheControl = "private, no-store"
                }
            },
            cancellationToken);
    }

    public async Task<Uri> CreateReadUriAsync(
        string blobName,
        TimeSpan lifetime,
        CancellationToken cancellationToken)
    {
        if (lifetime <= TimeSpan.Zero || lifetime > TimeSpan.FromMinutes(15))
        {
            throw new ArgumentOutOfRangeException(nameof(lifetime));
        }
        await EnsureContainerAsync(cancellationToken);
        var blob = _container.GetBlobClient(blobName);
        if (!await blob.ExistsAsync(cancellationToken))
        {
            throw new FileNotFoundException("The photo content does not exist.");
        }
        var now = DateTimeOffset.UtcNow;
        var sas = new BlobSasBuilder(
            BlobSasPermissions.Read,
            now.Add(lifetime))
        {
            BlobContainerName = _container.Name,
            BlobName = blobName,
            Resource = "b",
            StartsOn = now.AddMinutes(-1)
        };
        if (blob.CanGenerateSasUri)
        {
            return blob.GenerateSasUri(sas);
        }

        sas.Protocol = SasProtocol.Https;
        var key = await serviceClient.GetUserDelegationKeyAsync(
            now.AddMinutes(-1), now.Add(lifetime), cancellationToken);
        return new BlobUriBuilder(blob.Uri)
        {
            Sas = sas.ToSasQueryParameters(key.Value, serviceClient.AccountName)
        }.ToUri();
    }

    public async Task<byte[]> DownloadAsync(
        string blobName,
        CancellationToken cancellationToken)
    {
        await EnsureContainerAsync(cancellationToken);
        var response = await _container
            .GetBlobClient(blobName)
            .DownloadContentAsync(cancellationToken);
        return response.Value.Content.ToArray();
    }

    public async Task DeleteIfExistsAsync(
        string blobName,
        CancellationToken cancellationToken)
    {
        await EnsureContainerAsync(cancellationToken);
        await _container.GetBlobClient(blobName).DeleteIfExistsAsync(
            DeleteSnapshotsOption.IncludeSnapshots,
            cancellationToken: cancellationToken);
    }

    private Task EnsureContainerAsync(CancellationToken cancellationToken)
    {
        return serviceClient.CanGenerateAccountSasUri
            ? _container.CreateIfNotExistsAsync(
                PublicAccessType.None,
                cancellationToken: cancellationToken)
            : Task.CompletedTask;
    }
}
