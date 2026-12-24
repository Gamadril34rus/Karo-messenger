# ЧАРО лайт-сервер — один контейнер, ноль зависимостей
FROM node:20-alpine
WORKDIR /app
COPY server.js .
COPY www ./www
COPY package.json .
ENV PORT=3000 NODE_ENV=production
EXPOSE 3000
# База хранится в /app/data (на free-плане — в памяти + снапшоты в GitHub-ветку data)
RUN mkdir -p /app/data
CMD ["node", "server.js"]
