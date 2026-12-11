using System.Diagnostics;
using System.Net;
using System.Text.Json;
using ItemOrganizer.Api;
using Microsoft.ApplicationInsights;
using Microsoft.ApplicationInsights.Channel;
using Microsoft.ApplicationInsights.DataContracts;
using Microsoft.ApplicationInsights.Extensibility;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Routing;
using Microsoft.AspNetCore.Routing.Patterns;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;

namespace ItemOrganizer.Api.Tests;

public sealed class OperationalTests(ApiFactory factory) : IClassFixture<ApiFactory>
{
    [Fact]
    public async Task Telemetry_exports_only_safe_route_codes_and_correlation()
    {
        using var channel = new RecordingChannel();
        using var settings = new TelemetryConfiguration
        {
            ConnectionString = "InstrumentationKey=00000000-0000-0000-0000-000000000001",
            TelemetryChannel = channel
        };
        var telemetry = new OperationalTelemetry(new TelemetryClient(settings));
        using var activity = new Activity("fixture").Start();
        var context = new DefaultHttpContext();
        context.TraceIdentifier = "safe-correlation";
        context.Request.Method = "GET";
        context.Request.Path = "/api/v1/items/sensitive-item";
        context.Request.QueryString = new("?search=sensitive-query");
        context.Request.Headers.Authorization = "Bearer sensitive-token";
        context.SetEndpoint(new RouteEndpoint(
            _ => Task.CompletedTask,
            RoutePatternFactory.Parse("/api/v1/items/{itemId:guid}"), 0, null, null));
        context.Response.StatusCode = 403;

        telemetry.Request(context, DateTimeOffset.UtcNow, TimeSpan.FromMilliseconds(10));
        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            telemetry.DependencyAsync(DependencyOperation.PhotoDownload,
                () => Task.FromException(new InvalidOperationException("sensitive-provider-payload"))));

        var request = Assert.Single(channel.Items.OfType<RequestTelemetry>());
        Assert.Equal("GET /api/v1/items/{itemId:guid}", request.Name);
        Assert.Null(request.Url);
        Assert.Equal(activity.TraceId.ToString(), request.Context.Operation.Id);
        Assert.Equal("safe-correlation", request.Properties["correlationId"]);
        Assert.Equal("AuthorizationDenied", Assert.Single(channel.Items.OfType<EventTelemetry>()).Name);
        var dependency = Assert.Single(channel.Items.OfType<DependencyTelemetry>());
        Assert.Equal("DEPENDENCY_FAILURE", dependency.ResultCode);
        Assert.False(dependency.Success);
        var exported = JsonSerializer.Serialize(new
        {
            request.Name,
            request.Properties,
            dependency.Data,
            dependency.Target,
            dependency.ResultCode
        });
        Assert.DoesNotContain("sensitive", exported, StringComparison.OrdinalIgnoreCase);
        Assert.Empty(channel.Items.OfType<ExceptionTelemetry>());
    }

    [Fact]
    public async Task Provider_throttling_keeps_safe_status_without_exporting_payload()
    {
        using var channel = new RecordingChannel();
        using var settings = new TelemetryConfiguration
        {
            ConnectionString = "InstrumentationKey=00000000-0000-0000-0000-000000000001",
            TelemetryChannel = channel
        };
        var telemetry = new OperationalTelemetry(new TelemetryClient(settings));

        await Assert.ThrowsAsync<AnalysisProviderTransientException>(() =>
            telemetry.DependencyAsync(DependencyOperation.Analysis,
                () => Task.FromException(
                    new AnalysisProviderTransientException("private-provider-payload", statusCode: 429))));

        var dependency = Assert.Single(channel.Items.OfType<DependencyTelemetry>());
        Assert.Equal("429", dependency.ResultCode);
        Assert.False(dependency.Success);
        Assert.True(string.IsNullOrEmpty(dependency.Data));
        Assert.Empty(channel.Items.OfType<ExceptionTelemetry>());
    }

    [Fact]
    public async Task Rate_limit_is_per_owner_and_exempts_health_checks()
    {
        using var app = factory.WithWebHostBuilder(builder =>
            builder.UseSetting("RateLimits:RequestsPerMinute", "1"));
        using var client = Client(app, ApiFactory.OwnerId);
        using var other = Client(app, ApiFactory.OtherOwnerId);

        Assert.Equal(HttpStatusCode.OK, (await client.GetAsync("/api/v1/containers")).StatusCode);
        var rejected = await client.GetAsync("/api/v1/containers");
        Assert.Equal(HttpStatusCode.TooManyRequests, rejected.StatusCode);
        Assert.NotNull(rejected.Headers.RetryAfter);
        Assert.Equal("application/problem+json", rejected.Content.Headers.ContentType?.MediaType);
        Assert.True(rejected.Headers.Contains(CorrelationIdMiddleware.HeaderName));
        Assert.Equal(HttpStatusCode.OK, (await other.GetAsync("/api/v1/containers")).StatusCode);
        Assert.Equal(HttpStatusCode.OK, (await client.GetAsync("/api/v1/health/ready")).StatusCode);
        Assert.Equal(HttpStatusCode.OK, (await client.GetAsync("/api/v1/health/live")).StatusCode);
    }

    [Fact]
    public async Task Both_upload_routes_share_the_owner_upload_limit()
    {
        using var app = factory.WithWebHostBuilder(builder =>
            builder.UseSetting("RateLimits:UploadsPerMinute", "1"));
        using var client = Client(app, ApiFactory.OwnerId);

        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsync("/api/v1/photos", null)).StatusCode);
        var rejected = await client.PostAsync(
            $"/api/v1/containers/{ApiFactory.ContainerId}/photo-analyses", null);

        Assert.Equal(HttpStatusCode.TooManyRequests, rejected.StatusCode);
        Assert.NotNull(rejected.Headers.RetryAfter);
    }

    [Fact]
    public async Task Unhandled_failures_return_safe_problem_details_with_correlation()
    {
        using var app = factory.WithWebHostBuilder(builder => builder.ConfigureTestServices(services =>
        {
            services.RemoveAll<IDependencyReadiness>();
            services.AddSingleton<IDependencyReadiness, ThrowingDependencies>();
        }));
        using var client = app.CreateClient();

        var response = await client.GetAsync("/api/v1/health/ready");
        var body = await response.Content.ReadAsStringAsync();

        Assert.Equal(HttpStatusCode.InternalServerError, response.StatusCode);
        Assert.Equal("application/problem+json", response.Content.Headers.ContentType?.MediaType);
        Assert.Contains("correlationId", body);
        Assert.DoesNotContain("private-dependency-details", body);
        Assert.True(response.Headers.Contains(CorrelationIdMiddleware.HeaderName));
    }

    [Fact]
    public async Task Unavailable_dependency_fails_readiness_without_failing_liveness()
    {
        using var app = factory.WithWebHostBuilder(builder => builder.ConfigureTestServices(services =>
        {
            services.RemoveAll<IDependencyReadiness>();
            services.AddSingleton<IDependencyReadiness, UnavailableDependencies>();
        }));
        using var client = app.CreateClient();

        var ready = await client.GetAsync("/api/v1/health/ready");

        Assert.Equal(HttpStatusCode.ServiceUnavailable, ready.StatusCode);
        Assert.Equal("no-store", ready.Headers.CacheControl?.ToString());
        Assert.Equal(HttpStatusCode.OK, (await client.GetAsync("/api/v1/health/live")).StatusCode);
    }

    private static HttpClient Client(
        Microsoft.AspNetCore.Mvc.Testing.WebApplicationFactory<Program> app, Guid owner)
    {
        var client = app.CreateClient();
        client.DefaultRequestHeaders.Add("X-Test-Tenant", ApiFactory.TenantId.ToString());
        client.DefaultRequestHeaders.Add("X-Test-Owner", owner.ToString());
        client.DefaultRequestHeaders.Add("X-Test-Scope",
            $"{AuthorizationPolicies.Read} {AuthorizationPolicies.Write} {AuthorizationPolicies.Analyze}");
        return client;
    }

    private sealed class UnavailableDependencies : IDependencyReadiness
    {
        public Task<bool> IsReadyAsync(CancellationToken cancellationToken) => Task.FromResult(false);
    }

    private sealed class ThrowingDependencies : IDependencyReadiness
    {
        public Task<bool> IsReadyAsync(CancellationToken cancellationToken) =>
            throw new InvalidOperationException("private-dependency-details");
    }

    private sealed class RecordingChannel : ITelemetryChannel
    {
        public List<ITelemetry> Items { get; } = [];
        public bool? DeveloperMode { get; set; }
        public string EndpointAddress { get; set; } = "https://telemetry.invalid";
        public void Send(ITelemetry item) => Items.Add(item);
        public void Flush() { }
        public void Dispose() { }
    }
}
