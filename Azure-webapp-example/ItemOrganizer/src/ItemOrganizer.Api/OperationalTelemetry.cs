using System.Diagnostics;
using System.Globalization;
using Azure;
using Microsoft.ApplicationInsights;
using Microsoft.ApplicationInsights.Channel;
using Microsoft.ApplicationInsights.DataContracts;
using Microsoft.ApplicationInsights.Extensibility;
using Microsoft.AspNetCore.Routing;

namespace ItemOrganizer.Api;

public enum DependencyOperation
{
    PhotoUpload, PhotoReadUrl, PhotoDownload, PhotoDelete,
    QueueEnqueue, QueueReceive, QueueComplete, QueueRetry, QueueDeadLetter,
    Analysis, DatabaseReady, BlobReady, QueueReady, AiReady
}

public sealed class OperationalTelemetry(TelemetryClient client)
{
    public async Task<T> DependencyAsync<T>(
        DependencyOperation operation,
        Func<Task<T>> action)
    {
        var started = DateTimeOffset.UtcNow;
        var timer = Stopwatch.StartNew();
        var code = "OK";
        try
        {
            return await action();
        }
        catch (Exception exception)
        {
            code = exception switch
            {
                RequestFailedException azure => azure.Status.ToString(CultureInfo.InvariantCulture),
                AnalysisProviderRejectedException => "AI_PROVIDER_REJECTED_REQUEST",
                AnalysisProviderInvalidOutputException => "AI_OUTPUT_INVALID",
                AnalysisProviderTransientException { StatusCode: int status } => status.ToString(CultureInfo.InvariantCulture),
                AnalysisProviderTransientException => "AI_PROVIDER_TEMPORARY_FAILURE",
                OperationCanceledException => "CANCELLED",
                _ => "DEPENDENCY_FAILURE"
            };
            throw;
        }
        finally
        {
            var item = new DependencyTelemetry
            {
                Name = operation.ToString(),
                Type = "ItemOrganizer",
                Target = "configured-dependency",
                Timestamp = started,
                Duration = timer.Elapsed,
                ResultCode = code,
                Success = code == "OK"
            };
            Correlate(item);
            client.TrackDependency(item);
        }
    }

    public async Task DependencyAsync(DependencyOperation operation, Func<Task> action) =>
        await DependencyAsync(operation, async () =>
        {
            await action();
            return true;
        });

    public void Database(TimeSpan duration, bool success)
    {
        var item = new DependencyTelemetry
        {
            Name = "DatabaseCommand",
            Type = "PostgreSQL",
            Target = "configured-database",
            Duration = duration,
            Success = success,
            ResultCode = success ? "OK" : "DATABASE_FAILURE"
        };
        Correlate(item);
        client.TrackDependency(item);
    }

    public void AnalysisResult(Guid analysisId, string correlationId, AnalysisProcessingDisposition disposition)
    {
        var item = new EventTelemetry("AnalysisProcessing");
        item.Properties["analysisId"] = analysisId.ToString("D");
        item.Properties["correlationId"] = correlationId;
        item.Properties["disposition"] = disposition.ToString();
        Correlate(item);
        client.TrackEvent(item);
    }

    public void Request(HttpContext context, DateTimeOffset started, TimeSpan duration, int? failureStatus = null)
    {
        var route = (context.GetEndpoint() as RouteEndpoint)?.RoutePattern.RawText ?? "unmatched";
        var method = HttpMethods.IsGet(context.Request.Method) ? "GET"
            : HttpMethods.IsPost(context.Request.Method) ? "POST"
            : HttpMethods.IsPatch(context.Request.Method) ? "PATCH"
            : HttpMethods.IsPut(context.Request.Method) ? "PUT"
            : HttpMethods.IsDelete(context.Request.Method) ? "DELETE" : "OTHER";
        var status = failureStatus ?? context.Response.StatusCode;
        var request = new RequestTelemetry
        {
            Name = $"{method} {route}",
            Timestamp = started,
            Duration = duration,
            ResponseCode = status.ToString(CultureInfo.InvariantCulture),
            Success = status < 400
        };
        // Never export request URLs, headers, identities, bodies or exception messages.
        request.Properties["correlationId"] = context.TraceIdentifier;
        Correlate(request);
        if (Activity.Current is { } activity)
        {
            request.Id = activity.SpanId.ToString();
            request.Context.Operation.ParentId = activity.ParentSpanId == default
                ? null : activity.ParentSpanId.ToString();
        }
        client.TrackRequest(request);
        if (status is 401 or 403 or 429)
        {
            var signal = new EventTelemetry(status == 429 ? "RequestThrottled" : "AuthorizationDenied");
            signal.Properties["route"] = route;
            signal.Properties["status"] = request.ResponseCode;
            signal.Properties["correlationId"] = context.TraceIdentifier;
            Correlate(signal);
            client.TrackEvent(signal);
        }
    }

    private static void Correlate(ITelemetry item)
    {
        item.Context.Operation.Id = Activity.Current?.TraceId.ToString();
        item.Context.Operation.ParentId = Activity.Current?.SpanId.ToString();
    }
}

public sealed class OperationalTelemetryMiddleware(RequestDelegate next)
{
    public async Task InvokeAsync(HttpContext context, OperationalTelemetry telemetry)
    {
        var started = DateTimeOffset.UtcNow;
        var timer = Stopwatch.StartNew();
        int? failureStatus = null;
        try
        {
            await next(context);
        }
        catch (BadHttpRequestException exception)
        {
            failureStatus = exception.StatusCode;
            throw;
        }
        catch
        {
            failureStatus = StatusCodes.Status500InternalServerError;
            throw;
        }
        finally
        {
            telemetry.Request(context, started, timer.Elapsed, failureStatus);
        }
    }
}

public static class OperationalTelemetryRegistration
{
    public static IServiceCollection AddOperationalTelemetry(
        this IServiceCollection services, IConfiguration configuration)
    {
        services.AddSingleton(_ =>
        {
            var enabled = configuration.GetValue<bool>("Telemetry:Enabled");
            var connection = configuration["APPLICATIONINSIGHTS_CONNECTION_STRING"];
            if (enabled && string.IsNullOrWhiteSpace(connection))
            {
                throw new InvalidOperationException(
                    "APPLICATIONINSIGHTS_CONNECTION_STRING is required when Telemetry:Enabled is true.");
            }
            var settings = new TelemetryConfiguration { DisableTelemetry = !enabled };
            if (enabled)
            {
                settings.ConnectionString = connection;
            }
            return settings;
        });
        services.AddSingleton(provider =>
        {
            var client = new TelemetryClient(provider.GetRequiredService<TelemetryConfiguration>());
            client.Context.Cloud.RoleName = "ItemOrganizer.Api";
            return client;
        });
        services.AddSingleton<OperationalTelemetry>();
        services.AddSingleton<DatabaseTelemetryInterceptor>();
        services.AddHostedService<TelemetryShutdown>();
        return services;
    }
}

public sealed class TelemetryShutdown(TelemetryClient client) : IHostedService
{
    public Task StartAsync(CancellationToken cancellationToken) => Task.CompletedTask;
    public async Task StopAsync(CancellationToken cancellationToken) =>
        await client.FlushAsync(cancellationToken);
}
