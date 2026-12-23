FROM node:20-alpine
WORKDIR /app
COPY server.mjs ./
USER node
ENV HOST=0.0.0.0
ENV PORT=8088
EXPOSE 8088
CMD ["node", "server.mjs"]
