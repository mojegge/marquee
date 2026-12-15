#!/bin/sh
# Container entrypoint (python:3.12-slim). Python packages live in a venv on /app,
# so a restart only re-checks them instead of reinstalling from scratch.
set -e
if ! command -v ffmpeg >/dev/null; then apt-get update -qq && apt-get install -y -qq ffmpeg >/dev/null; fi
[ -x /app/.venv/bin/python ] || python -m venv /app/.venv
/app/.venv/bin/pip install -q -U "yt-dlp[default]" ytmusicapi deno librosa
exec /app/.venv/bin/python -u /app/app.py
