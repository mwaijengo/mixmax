FROM node:20-bookworm-slim
WORKDIR /app
RUN apt-get update && apt-get install -y --no-install-recommends python3 make g++ && rm -rf /var/lib/apt/lists/*
COPY package*.json ./
RUN npm ci --omit=dev
COPY src ./src
ENV NODE_ENV=production
# Railway injects PORT; attach a Railway Volume at /app/data for SQLite
ENV DB_PATH=/app/data/mixmax.db
EXPOSE 4000
CMD ["node", "src/server.js"]
