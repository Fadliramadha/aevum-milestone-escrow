# Serves the static demo UI (demo/index.html) — no build step, no secrets.
FROM nginx:alpine
COPY demo/ /usr/share/nginx/html/
EXPOSE 80
