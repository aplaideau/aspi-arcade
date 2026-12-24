FROM node:22-alpine
WORKDIR /app
COPY package.json index.js ./
ENV DATA_DIR=/data PORT=8090 NODE_ENV=production
RUN mkdir -p /data && chown node:node /data
USER node
EXPOSE 8090
HEALTHCHECK --interval=60s --timeout=5s CMD wget -qO- http://127.0.0.1:8090/v1/health || exit 1
CMD ["node", "index.js"]
