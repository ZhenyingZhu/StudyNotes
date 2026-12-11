using System.Text.Json;
using System.Text.Json.Serialization;
using ItemOrganizer.Api;
using ItemOrganizer.Infrastructure;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.Http.Features;
using Microsoft.EntityFrameworkCore;

var builder = WebApplication.CreateBuilder(args);
builder.Logging.AddFilter("Microsoft.AspNetCore.Hosting.Diagnostics", LogLevel.Warning);
builder.Logging.AddFilter("Microsoft.AspNetCore.Http.Result.RedirectResult", LogLevel.None);
builder.Logging.AddFilter("System.Net.Http.HttpClient", LogLevel.None);
builder.Logging.AddFilter("Microsoft.EntityFrameworkCore.Database.Command", LogLevel.None);
builder.Logging.AddFilter("Microsoft.EntityFrameworkCore.Update", LogLevel.None);
builder.Logging.AddFilter("Microsoft.EntityFrameworkCore.Query", LogLevel.None);

builder.Services.AddAzureResources(builder.Configuration);
builder.Services.AddOperationalTelemetry(builder.Configuration);
builder.Services.AddInventoryRateLimiting(builder.Configuration);
builder.Services.AddSingleton<AzureBlobPhotoStorage>();
builder.Services.AddSingleton<IPhotoStorage, ObservedPhotoStorage>();
builder.Services.AddScoped<IDependencyReadiness, DependencyReadiness>();
builder.Services.AddScoped<ItemCropService>();
builder.Services.AddScoped<PhotoRetentionCleanup>();
builder.Services.AddHostedService<PhotoRetentionWorker>();
builder.Services.AddAnalysisPipeline(builder.Configuration);
builder.Services.Configure<FormOptions>(options =>
{
    options.MultipartBodyLengthLimit = 11 * 1024 * 1024;
});
builder.WebHost.ConfigureKestrel(options => options.Limits.MaxRequestBodySize = 11 * 1024 * 1024);
builder.Services.AddProblemDetails();
builder.Services.AddExceptionHandler<SafeExceptionHandler>();
builder.Services.ConfigureHttpJsonOptions(options =>
{
    options.SerializerOptions.PropertyNamingPolicy = JsonNamingPolicy.CamelCase;
    options.SerializerOptions.Converters.Add(
        new JsonStringEnumConverter(JsonNamingPolicy.CamelCase));
});
builder.Services.AddOpenApi(options =>
{
    options.OpenApiVersion = Microsoft.OpenApi.OpenApiSpecVersion.OpenApi3_1;
});
builder.Services.AddHttpContextAccessor();
builder.Services.AddScoped<CurrentUserAccessor>();
builder.Services.AddCors(options =>
{
    options.AddDefaultPolicy(policy =>
    {
        var origins = builder.Configuration
            .GetSection("Cors:AllowedOrigins")
            .Get<string[]>()
            ?? ["http://localhost:5173"];
        policy.WithOrigins(origins)
            .AllowAnyHeader()
            .AllowAnyMethod()
            .WithExposedHeaders(
                "ETag",
                "Location",
                CorrelationIdMiddleware.HeaderName);
    });
});
builder.Services.AddSingleton<
    Microsoft.AspNetCore.Authorization.IAuthorizationMiddlewareResultHandler,
    ProblemDetailsAuthorizationResultHandler>();

var useDevelopmentAuthentication =
    builder.Environment.IsDevelopment()
    && builder.Configuration.GetValue<bool>(
        "DevelopmentAuthentication:Enabled");
if (useDevelopmentAuthentication)
{
    builder.Services
        .AddAuthentication(DevelopmentAuthenticationHandler.SchemeName)
        .AddScheme<
            Microsoft.AspNetCore.Authentication.AuthenticationSchemeOptions,
            DevelopmentAuthenticationHandler>(
            DevelopmentAuthenticationHandler.SchemeName,
            _ => { });
}
else
{
    builder.Services
        .AddAuthentication(JwtBearerDefaults.AuthenticationScheme)
        .AddJwtBearer(options =>
        {
            EntraAuthentication.Configure(options, builder.Configuration);
        });
    builder.Services.AddOptions<JwtBearerOptions>(JwtBearerDefaults.AuthenticationScheme).ValidateOnStart();
}
builder.Services.AddAuthorization(options =>
{
    options.AddPolicy(AuthorizationPolicies.Read, policy =>
    {
        policy.RequireAuthenticatedUser();
        policy.AddRequirements(
            new ScopeAccessRequirement(AuthorizationPolicies.Read));
    });
    options.AddPolicy(AuthorizationPolicies.Write, policy =>
    {
        policy.RequireAuthenticatedUser();
        policy.AddRequirements(
            new ScopeAccessRequirement(AuthorizationPolicies.Write));
    });
    options.AddPolicy(AuthorizationPolicies.Analyze, policy =>
    {
        policy.RequireAuthenticatedUser();
        policy.AddRequirements(
            new ScopeAccessRequirement(AuthorizationPolicies.Analyze));
    });
});
builder.Services.AddSingleton<
    Microsoft.AspNetCore.Authorization.IAuthorizationHandler,
    ScopeAccessHandler>();

var app = builder.Build();

app.UseExceptionHandler();
app.UseMiddleware<CorrelationIdMiddleware>();
app.UseMiddleware<OperationalTelemetryMiddleware>();
app.UseCors();
app.UseAuthentication();
app.UseRateLimiter();
app.UseAuthorization();

if (app.Environment.IsDevelopment())
{
    app.MapOpenApi();
}

app.MapReadEndpoints();
app.MapWriteEndpoints();
app.MapPhotoEndpoints();
app.MapAnalysisEndpoints();

app.Run();

public partial class Program;
