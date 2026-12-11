using Azure.Core;
using Azure.Identity;
using Azure.Storage.Blobs;
using Azure.Storage.Queues;
using ItemOrganizer.Infrastructure;
using Microsoft.EntityFrameworkCore;
using Npgsql;

namespace ItemOrganizer.Api;

public static class AzureResources
{
    public static IServiceCollection AddAzureResources(
        this IServiceCollection services,
        IConfiguration configuration)
    {
        services.AddSingleton<TokenCredential>(_ =>
        {
            var clientId = configuration["AzureResources:ManagedIdentityClientId"];
            return string.IsNullOrWhiteSpace(clientId)
                ? new DefaultAzureCredential()
                : new DefaultAzureCredential(new DefaultAzureCredentialOptions
                {
                    ManagedIdentityClientId = clientId
                });
        });
        services.AddSingleton(provider => CreateDataSource(
            configuration, provider.GetRequiredService<TokenCredential>()));
        services.AddDbContext<ItemOrganizerDbContext>((provider, options) =>
            options.UseNpgsql(provider.GetRequiredService<NpgsqlDataSource>())
                .AddInterceptors(provider.GetRequiredService<DatabaseTelemetryInterceptor>())
                .UseSnakeCaseNamingConvention());
        services.AddSingleton(provider => CreateBlobClient(
            configuration, provider.GetRequiredService<TokenCredential>()));
        services.AddSingleton(provider => CreateQueueClient(
            configuration, provider.GetRequiredService<TokenCredential>()));
        return services;
    }

    public static NpgsqlDataSource CreateDataSource(
        IConfiguration configuration,
        TokenCredential credential)
    {
        var connectionString = configuration["ITEMORGANIZER_DATABASE_CONNECTION"];
        if (string.IsNullOrWhiteSpace(connectionString))
        {
            throw new InvalidOperationException("ITEMORGANIZER_DATABASE_CONNECTION is required.");
        }

        var settings = new NpgsqlConnectionStringBuilder(connectionString);
        var builder = new NpgsqlDataSourceBuilder(connectionString);
        if (configuration.GetValue<bool>("Database:UseManagedIdentity"))
        {
            if (string.IsNullOrWhiteSpace(settings.Username)
                || !string.IsNullOrEmpty(settings.Password)
                || settings.Passfile is not null
                || settings.SslMode != SslMode.VerifyFull)
            {
                throw new InvalidOperationException(
                    "Managed database access requires Username, SSL Mode=VerifyFull, and no Password or Passfile.");
            }

            builder.UsePeriodicPasswordProvider(async (_, cancellationToken) =>
            {
                var token = await credential.GetTokenAsync(
                    new TokenRequestContext(["https://ossrdbms-aad.database.windows.net/.default"]),
                    cancellationToken);
                return token.Token;
            }, TimeSpan.FromMinutes(5), TimeSpan.FromSeconds(10));
        }

        return builder.Build();
    }

    public static BlobServiceClient CreateBlobClient(
        IConfiguration configuration,
        TokenCredential credential)
    {
        var uri = configuration["PhotoStorage:ServiceUri"];
        var connection = configuration["ITEMORGANIZER_STORAGE_CONNECTION"];
        var options = new BlobClientOptions(BlobClientOptions.ServiceVersion.V2024_11_04);
        if (!string.IsNullOrWhiteSpace(uri))
        {
            return new BlobServiceClient(
                RequireServiceUri(uri, "PhotoStorage:ServiceUri"), credential, options);
        }

        return new BlobServiceClient(RequireStorageConnection(connection), options);
    }

    public static QueueServiceClient CreateQueueClient(
        IConfiguration configuration,
        TokenCredential credential)
    {
        var uri = configuration["Analysis:QueueServiceUri"];
        var options = new QueueClientOptions { MessageEncoding = QueueMessageEncoding.Base64 };
        if (!string.IsNullOrWhiteSpace(uri))
        {
            return new QueueServiceClient(
                RequireServiceUri(uri, "Analysis:QueueServiceUri"), credential, options);
        }

        return new QueueServiceClient(
            RequireStorageConnection(configuration["ITEMORGANIZER_STORAGE_CONNECTION"]), options);
    }

    internal static Uri RequireServiceUri(string value, string setting)
    {
        if (!Uri.TryCreate(value, UriKind.Absolute, out var uri)
            || uri.Scheme != Uri.UriSchemeHttps
            || !string.IsNullOrEmpty(uri.UserInfo)
            || !string.IsNullOrEmpty(uri.Query)
            || !string.IsNullOrEmpty(uri.Fragment)
            || uri.AbsolutePath != "/")
        {
            throw new InvalidOperationException($"{setting} must be an HTTPS service root without credentials, query or fragment.");
        }

        return uri;
    }

    private static string RequireStorageConnection(string? connection) =>
        !string.IsNullOrWhiteSpace(connection)
            ? connection
            : throw new InvalidOperationException(
                "Configure managed-identity Blob/Queue service URIs or ITEMORGANIZER_STORAGE_CONNECTION.");
}
