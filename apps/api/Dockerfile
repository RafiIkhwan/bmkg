# Node >= 24.7 runs TypeScript directly and ships crypto.argon2, so there is no build step.
FROM node:24-alpine
WORKDIR /app
ENV NODE_ENV=production
COPY package.json package-lock.json ./
RUN npm ci --omit=dev
COPY src ./src
COPY drizzle ./drizzle
COPY scripts ./scripts
# FR-007 receipt photos. Created here so a fresh named volume inherits the `node` owner.
RUN mkdir -p /data/receipts && chown node:node /data/receipts
USER node
EXPOSE 3000
CMD ["node", "src/index.ts"]
