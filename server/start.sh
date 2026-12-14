#!/bin/sh
# Container entrypoint (python:3.12-slim). Installs tools, then runs the service.
set -e
if ! command -v ffmpeg >/dev/null; then apt-get update -qq && apt-get install -y -qq ffmpeg >/dev/null; fi
pip install -q -U "yt-dlp[default]" ytmusicapi deno
exec python -u /app/app.py
