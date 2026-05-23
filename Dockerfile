# Stage 1: Install all dependencies (including devDeps for the build)
FROM node:22-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci

# Stage 2: Build Next.js frontend + TypeScript backend
FROM node:22-alpine AS build
WORKDIR /app
COPY --from=deps /app/node_modules ./node_modules
COPY . .
RUN npm run build

# Stage 3: Production runtime image (lean)
FROM node:22-alpine AS runtime
WORKDIR /app
ENV NODE_ENV=production

# Install prod deps only
COPY package.json package-lock.json ./
RUN npm ci --omit=dev

# Copy build artefacts
COPY --from=build /app/.next ./.next
COPY --from=build /app/backend/dist ./backend/dist
COPY --from=build /app/public ./public
COPY --from=build /app/next.config.mjs ./next.config.mjs

EXPOSE 3001
CMD ["node", "-r", "dotenv/config", "backend/dist/app.js"]
