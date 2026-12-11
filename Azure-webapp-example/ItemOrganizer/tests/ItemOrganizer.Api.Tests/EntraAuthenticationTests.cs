using System.IdentityModel.Tokens.Jwt;
using System.Net;
using System.Net.Http.Json;
using System.Security.Claims;
using System.Security.Cryptography;
using ItemOrganizer.Api;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.JwtBearer;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.IdentityModel.Protocols;
using Microsoft.IdentityModel.Protocols.OpenIdConnect;
using Microsoft.IdentityModel.Tokens;

namespace ItemOrganizer.Api.Tests;

public sealed class EntraAuthenticationTests(ApiFactory factory) : IClassFixture<ApiFactory>
{
    [Theory]
    [InlineData("valid", HttpStatusCode.OK)]
    [InlineData("valid-write", HttpStatusCode.Created)]
    [InlineData("valid-analyze", HttpStatusCode.NotFound)]
    [InlineData("no-scope", HttpStatusCode.Forbidden)]
    [InlineData("wrong-scope", HttpStatusCode.Forbidden)]
    [InlineData("wrong-tenant", HttpStatusCode.Unauthorized)]
    [InlineData("wrong-audience", HttpStatusCode.Unauthorized)]
    [InlineData("wrong-issuer", HttpStatusCode.Unauthorized)]
    [InlineData("expired", HttpStatusCode.Unauthorized)]
    [InlineData("missing-owner", HttpStatusCode.Unauthorized)]
    [InlineData("wrong-signature", HttpStatusCode.Unauthorized)]
    public async Task Validates_signed_delegated_tokens_without_network(
        string scenario, HttpStatusCode expected)
    {
        using var rsa = RSA.Create(2048);
        var key = new RsaSecurityKey(rsa) { KeyId = "test-signing-key" };
        var issuer = $"https://login.microsoftonline.com/{ApiFactory.TenantId}/v2.0";
        using var application = factory.WithWebHostBuilder(builder =>
            builder.ConfigureTestServices(services =>
            {
                services.PostConfigure<AuthenticationOptions>(options =>
                {
                    options.DefaultAuthenticateScheme = JwtBearerDefaults.AuthenticationScheme;
                    options.DefaultChallengeScheme = JwtBearerDefaults.AuthenticationScheme;
                });
                services.PostConfigure<JwtBearerOptions>(
                    JwtBearerDefaults.AuthenticationScheme, options =>
                    {
                        var metadata = new OpenIdConnectConfiguration { Issuer = issuer };
                        metadata.SigningKeys.Add(key);
                        options.ConfigurationManager =
                            new StaticConfigurationManager<OpenIdConnectConfiguration>(metadata);
                    });
            }));
        using var client = application.CreateClient();
        using var otherRsa = RSA.Create(2048);
        var claims = new List<Claim>
        {
            new("tid", (scenario == "wrong-tenant" ? Guid.NewGuid() : ApiFactory.TenantId).ToString())
        };
        if (scenario != "missing-owner")
        {
            claims.Add(new("oid", ApiFactory.OwnerId.ToString()));
        }
        if (scenario != "no-scope")
        {
            claims.Add(new("scp", scenario switch
            {
                "wrong-scope" or "valid-write" => AuthorizationPolicies.Write,
                "valid-analyze" => AuthorizationPolicies.Analyze,
                _ => AuthorizationPolicies.Read
            }));
        }
        var token = new JwtSecurityToken(
            issuer: scenario == "wrong-issuer" ? "https://issuer.invalid/v2.0" : issuer,
            audience: scenario == "wrong-audience" ? "another-api" : "api://item-organizer-tests",
            claims: claims,
            notBefore: DateTime.UtcNow.AddHours(-2),
            expires: scenario == "expired" ? DateTime.UtcNow.AddHours(-1) : DateTime.UtcNow.AddMinutes(5),
            signingCredentials: new SigningCredentials(
                scenario == "wrong-signature"
                    ? new RsaSecurityKey(otherRsa) { KeyId = key.KeyId } : key,
                SecurityAlgorithms.RsaSha256));
        client.DefaultRequestHeaders.Authorization = new(
            "Bearer", new JwtSecurityTokenHandler().WriteToken(token));

        var response = scenario switch
        {
            "valid-write" => await client.PostAsJsonAsync("/api/v1/containers", new { name = "Signed writer" }),
            "valid-analyze" => await client.PostAsync($"/api/v1/photos/{Guid.NewGuid()}/analyses", null),
            _ => await client.GetAsync("/api/v1/containers")
        };

        Assert.Equal(expected, response.StatusCode);
        Assert.True(response.Headers.Contains(CorrelationIdMiddleware.HeaderName));
    }

    [Theory]
    [InlineData(AuthorizationPolicies.Write, "/api/v1/containers/30000000-0000-0000-0000-000000000001/photo-analyses")]
    [InlineData(AuthorizationPolicies.Analyze, "/api/v1/containers/30000000-0000-0000-0000-000000000001/photo-analyses")]
    public async Task Combined_workflow_requires_both_scopes(string scope, string route)
    {
        using var client = factory.CreateClient();
        client.DefaultRequestHeaders.Add("X-Test-Tenant", ApiFactory.TenantId.ToString());
        client.DefaultRequestHeaders.Add("X-Test-Owner", ApiFactory.OwnerId.ToString());
        client.DefaultRequestHeaders.Add("X-Test-Scope", scope);

        var response = await client.PostAsync(route, null);

        Assert.Equal(HttpStatusCode.Forbidden, response.StatusCode);
    }
}
