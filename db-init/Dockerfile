FROM node:24.19.0-bookworm-slim

WORKDIR /app

RUN apt-get update \
    && apt-get install -y --no-install-recommends openssl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY package.json ./package.json
RUN npm install

COPY prisma ./prisma
RUN npx prisma generate

ENV NODE_ENV=production

CMD ["npx", "prisma", "migrate", "deploy"]
