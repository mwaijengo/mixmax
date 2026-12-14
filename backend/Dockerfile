FROM node:20-bookworm-slim
WORKDIR /app
RUN apt-get update && apt-get install -y --no-install-recommends python3 make g++ && rm -rf /var/lib/apt/lists/*
COPY package*.json ./
RUN npm ci --omit=dev
COPY src ./src
ENV NODE_ENV=production
# Railway injects PORT; SQLite lives on a mounted volume at /app/data
ENV DB_PATH=/app/data/mixmax.db
VOLUME ["/app/data"]
EXPOSE 4000
CMD ["node", "src/server.js"]
