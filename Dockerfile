# Monorepo-friendly image: build with Root Directory = repository root.
FROM node:20-bookworm-slim
WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends python3 make g++ \
  && rm -rf /var/lib/apt/lists/*

COPY backend/package*.json ./
RUN npm ci --omit=dev

COPY backend/src ./src
COPY backend/start.sh ./start.sh
RUN chmod +x ./start.sh && mkdir -p /data

ENV NODE_ENV=production
ENV DB_PATH=/data/mixmax.db

EXPOSE 4000
CMD ["./start.sh"]
