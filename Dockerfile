# Optional: use if Railway Root Directory = repository root.
FROM node:20-bookworm
WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends python3 make g++ \
  && rm -rf /var/lib/apt/lists/*

COPY backend/package*.json ./
RUN npm ci --omit=dev && npm rebuild better-sqlite3

COPY backend/src ./src
RUN mkdir -p /data

ENV NODE_ENV=production
ENV DB_PATH=/data/mixmax.db

EXPOSE 4000
CMD ["node", "src/server.js"]
