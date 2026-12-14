FROM node:22-bookworm
WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends python3 make g++ \
  && rm -rf /var/lib/apt/lists/*

COPY package*.json ./
RUN npm ci --omit=dev

COPY src ./src
RUN mkdir -p /data /app/data

ENV NODE_ENV=production
ENV DB_PATH=/data/mixmax.db

EXPOSE 4000
# Plain node — no shell script (avoids shebang/permission crashes on Railway).
CMD ["node", "src/server.js"]
