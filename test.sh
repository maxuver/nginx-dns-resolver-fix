#!/usr/bin/env bash
# Quick local sanity-check.
set -euo pipefail

echo ">>> Bringing up the stack"
docker compose up -d

echo ">>> nginx config validation"
docker compose exec -T nginx nginx -t

echo ">>> Both configs are syntactically valid:"
docker run --rm -v "$PWD/nginx:/etc/nginx/conf.d:ro" nginx:1.27-alpine \
  nginx -t -c /etc/nginx/conf.d/after.conf

echo "OK"
