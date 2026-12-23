# location_integrity verifier: verifies check-ins for backends in any language.
#
#   docker build -t location-integrity-verifier services/verifier
#   docker run -p 8080:8080 -v verifier-data:/data \
#     -e VERIFIER_API_KEY=$(openssl rand -hex 32) location-integrity-verifier

FROM dart:stable AS build
WORKDIR /app
COPY pubspec.yaml ./
RUN dart pub get
COPY bin bin
COPY lib lib
RUN dart pub get --offline \
 && dart compile exe bin/server.dart -o /app/server \
 && mkdir /data

# Minimal image: the compiled server, the Dart runtime libraries and CA
# certificates (for Google's API), and nothing else.
FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /app/server /app/server
COPY certs /app/certs
COPY --from=build --chown=65532:65532 /data /data

ENV PORT=8080 \
    DATA_DIR=/data \
    APPLE_ROOT_CA_FILE=/app/certs/Apple_App_Attestation_Root_CA.pem

USER 65532:65532
VOLUME /data
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s CMD ["/app/server", "healthcheck"]
ENTRYPOINT ["/app/server"]
