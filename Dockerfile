# syntax=docker/dockerfile:1
FROM maven:3.9.9-eclipse-temurin-21 AS build
WORKDIR /build
COPY pom.xml .
COPY src/main src/main
RUN mvn -B -ntp -DskipTests package
# Tomcat, Actuator and JVM metrics use more modules than the application bytecode directly imports.
RUN jlink \
    --add-modules java.base,java.compiler,java.desktop,java.instrument,java.logging,java.management,java.naming,java.net.http,java.rmi,java.security.jgss,java.sql,java.xml,jdk.crypto.ec,jdk.management,jdk.unsupported,jdk.zipfs \
    --strip-debug --no-header-files --no-man-pages --compress=zip-9 \
    --output /opt/runtime

FROM gcr.io/distroless/cc-debian12:nonroot
WORKDIR /app
COPY --from=build /opt/runtime /opt/java
COPY --from=build /build/target/lib/ /app/lib/
COPY --from=build /build/target/sentiment.jar /app/sentiment.jar
ENV JAVA_HOME=/opt/java
USER 10001:10001
EXPOSE 8080 8081
ENTRYPOINT ["/opt/java/bin/java", "-XX:MaxRAMPercentage=50", "-Djava.io.tmpdir=/tmp", "-jar", "/app/sentiment.jar"]
