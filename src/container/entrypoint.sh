#!/bin/sh
set -eu

# FC 挂载的是共享 NAS 根目录，Gitea 的目录都在 GITEA_WORK_DIR 下独占
APP_DIR="${GITEA_WORK_DIR:-/data/git}"
APP_DATA="${GITEA__server__APP_DATA_PATH:-${APP_DIR}/data}"

mkdir -p \
  "${APP_DATA}" \
  "${APP_DATA}/conf" \
  "${APP_DATA}/tmp/local-repo" \
  "${APP_DATA}/uploads" \
  "${APP_DATA}/indexers/issues.bleve" \
  "${APP_DATA}/sessions" \
  "${APP_DATA}/avatars" \
  "${APP_DATA}/repo-avatars" \
  "${APP_DATA}/attachments" \
  "${APP_DATA}/log" \
  "${APP_DATA}/lfs" \
  "${APP_DIR}/repositories"

if [ "$(id -u)" = "0" ]; then
  chown -R "${USER_UID:-1000}:${USER_GID:-1000}" "${APP_DIR}"
fi

exec /usr/bin/entrypoint "$@"
