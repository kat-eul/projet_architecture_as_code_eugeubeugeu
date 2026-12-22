#!/bin/bash
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y ca-certificates curl docker.io nginx unzip
systemctl enable --now docker

curl --fail --location --silent --show-error \
  https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip \
  -o /tmp/awscliv2.zip
unzip -q /tmp/awscliv2.zip -d /tmp
/tmp/aws/install
rm -rf /tmp/aws /tmp/awscliv2.zip

REGION="${region}"
REPOSITORY_URL="${ecr_repository_url}"
REGISTRY="$(printf '%s' "$REPOSITORY_URL" | cut -d/ -f1)"
IMAGE="${ecr_repository_url}:phase5"

aws ecr get-login-password --region "$REGION" |
  docker login --username AWS --password-stdin "$REGISTRY"
docker pull "$IMAGE"
docker logout "$REGISTRY"

docker run --rm --network host \
  -e AWS_REGION="$REGION" \
  --entrypoint node "$IMAGE" -e '
const AWS = require("aws-sdk");
const mysql = require("mysql2/promise");

(async () => {
  const secret = await new AWS.SecretsManager({ region: process.env.AWS_REGION })
    .getSecretValue({ SecretId: "Mydbsecret" }).promise();
  const credentials = JSON.parse(secret.SecretString);
  const connection = await mysql.createConnection({
    host: credentials.host,
    user: credentials.user,
    password: credentials.password,
    database: credentials.db
  });
  try {
    await connection.query(`CREATE TABLE IF NOT EXISTS students (
      id INT NOT NULL AUTO_INCREMENT,
      name VARCHAR(255) NOT NULL,
      address VARCHAR(255) NOT NULL,
      city VARCHAR(255) NOT NULL,
      state VARCHAR(100) NOT NULL,
      email VARCHAR(255),
      phone VARCHAR(32) NOT NULL,
      PRIMARY KEY (id)
    )`);
  } finally {
    await connection.end();
  }
})().catch(error => {
  console.error("Database initialization failed:", error.message);
  process.exit(1);
});
'

docker rm -f students-app >/dev/null 2>&1 || true
docker run --detach \
  --name students-app \
  --network host \
  --restart unless-stopped \
  -e APP_PORT=3000 \
  "$IMAGE"

health_status=""
for attempt in $(seq 1 60); do
  health_status="$(docker inspect --format='{{.State.Health.Status}}' students-app 2>/dev/null || true)"
  if [ "$health_status" = "healthy" ]; then
    break
  fi
  sleep 2
done

if [ "$health_status" != "healthy" ]; then
  docker logs students-app
  echo "The application container did not become healthy." >&2
  exit 1
fi

cat > /etc/nginx/sites-available/students-app <<'NGINX'
server {
  listen 80 default_server;
  server_name _;

  location / {
    proxy_pass http://127.0.0.1:3000;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
  }
}
NGINX

rm -f /etc/nginx/sites-enabled/default
ln -sfn /etc/nginx/sites-available/students-app /etc/nginx/sites-enabled/students-app
nginx -t
systemctl enable nginx
systemctl restart nginx
