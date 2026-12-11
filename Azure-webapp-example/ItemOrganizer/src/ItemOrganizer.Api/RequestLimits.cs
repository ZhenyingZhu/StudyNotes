using System.Globalization;
using System.Threading.RateLimiting;
using Microsoft.AspNetCore.RateLimiting;

namespace ItemOrganizer.Api;

public static class RequestLimits
{
    public static IServiceCollection AddInventoryRateLimiting(
        this IServiceCollection services, IConfiguration configuration)
    {
        var requests = configuration.GetValue("RateLimits:RequestsPerMinute", 120);
        var uploads = configuration.GetValue("RateLimits:UploadsPerMinute", 10);
        if (requests < 1 || uploads < 1)
        {
            throw new InvalidOperationException("Rate limits must be positive.");
        }
        services.AddRateLimiter(options =>
        {
            options.GlobalLimiter = PartitionedRateLimiter.Create<HttpContext, string>(context =>
            {
                if (context.Request.Path == "/api/v1/health/live"
                    || context.Request.Path == "/api/v1/health/ready")
                {
                    return RateLimitPartition.GetNoLimiter("unlimited");
                }

                var upload = HttpMethods.IsPost(context.Request.Method)
                    && (context.Request.Path == "/api/v1/photos"
                        || context.GetEndpoint()?.Metadata.GetMetadata<PhotoUploadLimit>() is not null);
                var identity = context.User.Identity?.IsAuthenticated == true
                    ? string.Join(':', context.User.FindFirst("tid")?.Value, context.User.FindFirst("oid")?.Value)
                    : $"anonymous:{context.Connection.RemoteIpAddress}";
                var key = $"{identity}:{(upload ? "upload" : "request")}";
                return RateLimitPartition.GetFixedWindowLimiter(key, _ => new FixedWindowRateLimiterOptions
                {
                    PermitLimit = upload ? uploads : requests,
                    Window = TimeSpan.FromMinutes(1),
                    QueueLimit = 0,
                    AutoReplenishment = true
                });
            });
            options.OnRejected = async (rejection, cancellationToken) =>
            {
                var retry = rejection.Lease.TryGetMetadata(MetadataName.RetryAfter, out var remaining)
                    ? Math.Max(1, (int)Math.Ceiling(remaining.TotalSeconds)) : 60;
                rejection.HttpContext.Response.Headers.RetryAfter =
                    retry.ToString(CultureInfo.InvariantCulture);
                await Results.Problem(
                    statusCode: StatusCodes.Status429TooManyRequests,
                    title: "Request limit exceeded. Retry later.",
                    extensions: new Dictionary<string, object?>
                    {
                        ["correlationId"] = rejection.HttpContext.TraceIdentifier
                    }).ExecuteAsync(rejection.HttpContext);
            };
        });
        return services;
    }
}

public sealed record PhotoUploadLimit;
