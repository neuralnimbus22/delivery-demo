# The Corner Coffee image.
#
# Only COPY steps, no RUN: nothing is compiled, so the build takes seconds and the
# same Dockerfile builds for Intel/AMD and Apple Silicon machines without emulation.
#
# The pipeline writes app/build-info.json before it builds, so the commit, message,
# author, pull request number and build time are baked into the image.
# The environment name is NOT in the image: Kubernetes sets ENVIRONMENT when the
# container starts. Same image, different config.

FROM node:22-alpine

ENV NODE_ENV=production \
    PORT=8080

WORKDIR /app
COPY app/ ./

USER node
EXPOSE 8080
CMD ["node", "server.js"]
