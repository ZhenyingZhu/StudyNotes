using System.Net;
using System.Text;
using Azure.Core;
using Azure.Core.Pipeline;
using Azure.Storage.Blobs;
using ItemOrganizer.Api;
using Microsoft.Extensions.Configuration;

namespace ItemOrganizer.Api.Tests;

public sealed class AzureResourcesTests
{
    [Theory]
    [InlineData("Host=example;Username=worker;SSL Mode=Require")]
    [InlineData("Host=example;Username=worker;SSL Mode=VerifyFull;Password=not-a-real-password")]
    [InlineData("Host=example;SSL Mode=VerifyFull")]
    public void Managed_database_rejects_password_or_unverified_TLS(string connection)
    {
        var configuration = Configure(new()
        {
            ["ITEMORGANIZER_DATABASE_CONNECTION"] = connection,
            ["Database:UseManagedIdentity"] = "true"
        });

        Assert.Throws<InvalidOperationException>(() =>
            AzureResources.CreateDataSource(configuration, new TestCredential()));
    }

    [Theory]
    [InlineData("http://storage.invalid/")]
    [InlineData("https://storage.invalid/?sig=not-a-secret")]
    [InlineData("https://storage.invalid/container")]
    public void Managed_storage_rejects_non_service_endpoints(string uri)
    {
        var configuration = Configure(new() { ["PhotoStorage:ServiceUri"] = uri });

        Assert.Throws<InvalidOperationException>(() =>
            AzureResources.CreateBlobClient(configuration, new TestCredential()));
    }

    [Fact]
    public async Task Managed_database_fetches_renewable_Entra_password_for_database_scope()
    {
        var credential = new TestCredential();
        await using var dataSource = AzureResources.CreateDataSource(Configure(new()
        {
            ["ITEMORGANIZER_DATABASE_CONNECTION"] =
                "Host=database.invalid;Username=worker;Database=inventory;SSL Mode=VerifyFull",
            ["Database:UseManagedIdentity"] = "true"
        }), credential);

        var scopes = await credential.Request.Task.WaitAsync(TimeSpan.FromSeconds(5));

        Assert.Equal(["https://ossrdbms-aad.database.windows.net/.default"], scopes);
    }

    [Fact]
    public async Task Managed_blob_read_uses_read_only_user_delegation_SAS_without_creating_container()
    {
        var handler = new DelegationHandler();
        var options = new BlobClientOptions(BlobClientOptions.ServiceVersion.V2024_11_04)
        {
            Transport = new HttpClientTransport(new HttpClient(handler))
        };
        var service = new BlobServiceClient(
            new Uri("https://fixture.blob.core.windows.net/"), new TestCredential(), options);
        var storage = new AzureBlobPhotoStorage(service, Configure(new()));

        var uri = await storage.CreateReadUriAsync("private/fixture.png", TimeSpan.FromMinutes(5), default);

        Assert.Contains("sp=r", uri.Query);
        Assert.Contains("sr=b", uri.Query);
        Assert.Contains("skoid=", uri.Query);
        Assert.Contains("spr=https", uri.Query);
        Assert.Equal("/photos/private/fixture.png", uri.AbsolutePath);
        Assert.Equal(new[] { HttpMethod.Head, HttpMethod.Post }, handler.Methods);
    }

    private static IConfiguration Configure(Dictionary<string, string?> values) =>
        new ConfigurationBuilder().AddInMemoryCollection(values).Build();

    private sealed class TestCredential : TokenCredential
    {
        public TaskCompletionSource<string[]> Request { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

        public override AccessToken GetToken(TokenRequestContext requestContext, CancellationToken cancellationToken)
        {
            Request.TrySetResult(requestContext.Scopes);
            return new("fixture-token", DateTimeOffset.UtcNow.AddHours(1));
        }

        public override ValueTask<AccessToken> GetTokenAsync(
            TokenRequestContext requestContext, CancellationToken cancellationToken) =>
            ValueTask.FromResult(GetToken(requestContext, cancellationToken));
    }

    private sealed class DelegationHandler : HttpMessageHandler
    {
        public List<HttpMethod> Methods { get; } = [];

        protected override Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Methods.Add(request.Method);
            if (request.Method == HttpMethod.Head)
            {
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new ByteArrayContent([])
                });
            }
            Assert.Equal(HttpMethod.Post, request.Method);
            Assert.Contains("comp=userdelegationkey", request.RequestUri!.Query);
            var now = DateTimeOffset.UtcNow;
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(
                    $"""
                    <UserDelegationKey>
                    <SignedOid>10000000-0000-0000-0000-000000000001</SignedOid>
                    <SignedTid>20000000-0000-0000-0000-000000000001</SignedTid>
                    <SignedStart>{now.AddMinutes(-1):O}</SignedStart>
                    <SignedExpiry>{now.AddMinutes(5):O}</SignedExpiry>
                    <SignedService>b</SignedService>
                    <SignedVersion>2024-11-04</SignedVersion>
                    <Value>{Convert.ToBase64String(new byte[32])}</Value>
                    </UserDelegationKey>
                    """, Encoding.UTF8, "application/xml")
            });
        }
    }
}
