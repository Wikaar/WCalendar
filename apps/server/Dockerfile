# syntax=docker/dockerfile:1
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src
COPY global.json Directory.Build.props Directory.Packages.props .editorconfig ./
COPY src/WCalendar.Api/WCalendar.Api.csproj src/WCalendar.Api/
COPY src/WCalendar.Infrastructure/WCalendar.Infrastructure.csproj src/WCalendar.Infrastructure/
RUN dotnet restore src/WCalendar.Api/WCalendar.Api.csproj
COPY src/ src/
RUN dotnet publish src/WCalendar.Api/WCalendar.Api.csproj -c Release -o /app --no-restore

FROM mcr.microsoft.com/dotnet/aspnet:10.0 AS runtime
WORKDIR /app
ENV ASPNETCORE_HTTP_PORTS=8080 \
    DOTNET_CLI_TELEMETRY_OPTOUT=1
COPY --from=build /app .
USER $APP_UID
EXPOSE 8080
HEALTHCHECK --interval=15s --timeout=6s --start-period=20s --retries=3 \
  CMD ["dotnet", "WCalendar.Api.dll", "--healthcheck"]
ENTRYPOINT ["dotnet", "WCalendar.Api.dll"]
