#!/usr/bin/env bash
# Generate Go (+ optional gRPC) stubs from protocol/scepter/v1/core.proto
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROTO_DIR="$ROOT/protocol"
OUT_DIR="$ROOT/protocol/gen/go"

if ! command -v protoc >/dev/null; then
  echo "protoc not found — brew install protobuf" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"

# Prefer local plugins if installed
export PATH="$(go env GOPATH 2>/dev/null)/bin:${PATH:-}"

GEN_ARGS=(--proto_path="$PROTO_DIR" --go_out="$OUT_DIR" --go_opt=paths=source_relative)

if command -v protoc-gen-go >/dev/null; then
  echo "Generating Go messages…"
  protoc "${GEN_ARGS[@]}" scepter/v1/core.proto
else
  echo "protoc-gen-go missing — install:"
  echo "  go install google.golang.org/protobuf/cmd/protoc-gen-go@latest"
  exit 1
fi

if command -v protoc-gen-go-grpc >/dev/null; then
  echo "Generating gRPC stubs…"
  protoc --proto_path="$PROTO_DIR" \
    --go-grpc_out="$OUT_DIR" --go-grpc_opt=paths=source_relative \
    scepter/v1/core.proto
else
  echo "(skip gRPC) install: go install google.golang.org/grpc/cmd/protoc-gen-go-grpc@latest"
fi

echo "OK: $OUT_DIR/scepter/v1/"
