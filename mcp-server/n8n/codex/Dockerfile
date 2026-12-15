FROM node:22-bookworm-slim

RUN npm install --global @openai/codex \
    && mkdir -p /home/node/.codex \
    && chown node:node /home/node/.codex
WORKDIR /app
COPY runner.mjs ./
COPY prompts ./prompts
USER node
CMD ["node", "runner.mjs"]
