# ЧАРО лайт-сервер — один контейнер, ноль зависимостей
FROM node:20-alpine
WORKDIR /app
COPY server.js .
COPY www ./www
COPY package.json .
ENV PORT=3000
EXPOSE 3000
# Данные (JSON-база и медиа) — в том, куда смонтирован volume
VOLUME ["/app/data"]
CMD ["node", "server.js"]
