ARG GITEA_VERSION=28.5.0
FROM gitea/gitea:${GITEA_VERSION}

COPY entrypoint.sh /usr/local/bin/qtcloud-entrypoint
RUN chmod 0755 /usr/local/bin/qtcloud-entrypoint

ENTRYPOINT ["/usr/local/bin/qtcloud-entrypoint"]
