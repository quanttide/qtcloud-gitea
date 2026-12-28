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
  # NFS 常因 root_squash/权限组拒绝 chown；FC 已按 USER_UID/GID 挂载，
  # 挂载点属主正确，因此 chown 失败只告警、不阻断启动。
  chown -R "${USER_UID:-1000}:${USER_GID:-1000}" "${APP_DIR}" 2>/dev/null \
    || echo "qtcloud-entrypoint: warn: chown ${APP_DIR} denied by NAS, continue with mount uid/gid"
fi

exec /usr/bin/entrypoint "$@"
