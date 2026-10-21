# Build stage needs Maven — eclipse-temurin JDK images don't ship it.
FROM maven:3.9-eclipse-temurin-21-alpine AS build
WORKDIR /app
COPY pom.xml .
# Warm the dependency cache in its own layer so source-only changes rebuild fast.
RUN mvn -q -B dependency:go-offline
COPY src/ src/
RUN mvn -q -B package -DskipTests

FROM eclipse-temurin:21-jre-alpine
LABEL org.opencontainers.image.title="NOOP Cloud Server" \
      org.opencontainers.image.description="Spring Boot backend for NOOP cloud sync" \
      org.opencontainers.image.licenses="MIT"

RUN addgroup -S noop && adduser -S noop -G noop

WORKDIR /app
COPY --from=build /app/target/noop-server-*.jar app.jar
RUN chown -R noop:noop /app

USER noop

EXPOSE 8080

HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=3 \
  CMD wget -qO- http://localhost:8080/actuator/health || exit 1

ENTRYPOINT ["java", \
  "-XX:MaxRAMPercentage=75.0", \
  "-XX:InitialRAMPercentage=50.0", \
  "-XX:+UseG1GC", \
  "-XX:+ExitOnOutOfMemoryError", \
  "-Djava.security.egd=file:/dev/./urandom", \
  "-jar", "app.jar"]
