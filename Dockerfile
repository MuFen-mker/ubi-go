# syntax=docker/dockerfile:1

# ---- build stage -------------------------------------------------------
# 编译阶段与目标架构无关：BuildKit 会把 TARGETARCH 注入成 amd64 / arm64，
# 配合 CGO_ENABLED=0（本项目所有依赖均为纯 Go，无需 C 工具链），
# 因此同一个 Dockerfile 既能产出 amd64 也能产出 arm64 的二进制。
FROM --platform=$BUILDPLATFORM golang:1.25-bookworm AS build

ARG TARGETOS
ARG TARGETARCH

WORKDIR /src

# 先只拷贝依赖清单，让 go mod download 的层可被缓存
COPY go.mod go.sum ./
RUN go mod download

COPY . .

RUN CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} \
    go build -trimpath -ldflags="-s -w" -o /out/ubi-go .

# ---- runtime stage -----------------------------------------------------
FROM debian:trixie-slim

# chromium: headless 登录（DataDome）所需；trixie 官方有 arm64 版本
# fonts-*/chromium 运行所需的字体，缺失会导致页面渲染异常、反检测失效
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    chromium \
    chromium-sandbox \
    tzdata \
    fonts-liberation \
    fonts-noto-color-emoji \
    && update-ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app/ubi-go

# 程序运行时会在工作目录下读写这些路径（见 internal/auth/constants.go），
# 预先建好目录，避免挂载卷时因权限不足而失败。
RUN mkdir -p /app/ubi-go/caching /app/ubi-go/config

COPY --from=build /out/ubi-go /app/ubi-go/ubi-go

# envparser 用 .project-root 作为「项目根」标记文件（找不到入口时会报
# "project root not found"），因此必须随镜像一起带上。
# 注意：.env 不能 COPY —— 它被 .gitignore 忽略，CI 里根本不存在，
# COPY 会直接导致构建失败；且它含账号密码，不应打进公开镜像。
# .env 通过 docker-compose 的 env_file 在运行时以文件形式挂载/注入。
COPY .project-root /app/ubi-go/.project-root

# 运行时配置默认值；实际值由 .env / compose 覆盖
ENV CHROMIUM_CMD=/usr/bin/chromium \
    API_PORT=8080

EXPOSE 8080

ENTRYPOINT ["/app/ubi-go/ubi-go"]
