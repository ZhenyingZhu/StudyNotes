using Microsoft.AspNetCore.Diagnostics;

namespace ItemOrganizer.Api;

public sealed class SafeExceptionHandler(ILogger<SafeExceptionHandler> logger) : IExceptionHandler
{
    public async ValueTask<bool> TryHandleAsync(
        HttpContext context, Exception exception, CancellationToken cancellationToken)
    {
        var status = exception is BadHttpRequestException { StatusCode: 413 }
            ? StatusCodes.Status413PayloadTooLarge
            : exception is BadHttpRequestException { StatusCode: 400 }
                ? StatusCodes.Status400BadRequest : StatusCodes.Status500InternalServerError;
        logger.Log(
            status == 500 ? LogLevel.Error : LogLevel.Warning,
            "Request failure ({FailureType}, {StatusCode}). Correlation ID: {CorrelationId}",
            exception.GetType().Name, status, context.TraceIdentifier);
        await Results.Problem(
            statusCode: status,
            title: status == 413 ? "Request body exceeds the allowed size."
                : status == 400 ? "The request is malformed." : "An unexpected error occurred.",
            extensions: new Dictionary<string, object?>
            {
                ["correlationId"] = context.TraceIdentifier
            }).ExecuteAsync(context);
        return true;
    }
}
