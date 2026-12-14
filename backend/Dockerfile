FROM node:20-bookworm-slim
WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends \
    python3 make g++ \
    && rm -rf /var/lib/apt/lists/*

COPY package*.json ./
RUN npm ci --omit=dev

COPY src ./src
COPY start.sh ./start.sh
RUN chmod +x ./start.sh && mkdir -p /data

ENV NODE_ENV=production
# Keep DB outside /app so a misconfigured volume on /app cannot hide node_modules/src.
ENV DB_PATH=/data/mixmax.db

EXPOSE 4000
CMD ["./start.sh"]
