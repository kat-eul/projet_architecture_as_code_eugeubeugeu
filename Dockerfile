FROM alpine:3.21 AS app-source

RUN apk add --no-cache ca-certificates curl unzip

ARG APP_CODE_URL=https://aws-tc-largeobjects.s3.us-west-2.amazonaws.com/CUR-TF-200-ACCAP1-1-91571/1-lab-capstone-project-1/code.zip

RUN mkdir -p /src \
    && curl --fail --location --silent --show-error "$APP_CODE_URL" -o /tmp/app.zip \
    && unzip -q /tmp/app.zip -d /src \
    && rm /tmp/app.zip

FROM node:22-bookworm-slim

ENV NODE_ENV=production \
    APP_PORT=3000

WORKDIR /app
COPY --from=app-source --chown=node:node /src/resources/codebase_partner/ ./

RUN npm ci --omit=dev \
    && npm install --omit=dev --no-save aws-sdk@2.1693.0 \
    && npm cache clean --force

USER node

EXPOSE 3000

HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
  CMD node -e "require('http').get('http://127.0.0.1:3000/', response => process.exit(response.statusCode < 400 ? 0 : 1)).on('error', () => process.exit(1))"

CMD ["npm", "start"]
