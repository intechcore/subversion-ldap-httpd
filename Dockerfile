FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0

LABEL org.opencontainers.image.title="subversion-ldap-httpd" \
      org.opencontainers.image.description="Apache Subversion with LDAP authentication on Debian 13" \
      org.opencontainers.image.source="https://github.com/intechcore/subversion-ldap-httpd" \
      org.opencontainers.image.documentation="https://github.com/intechcore/subversion-ldap-httpd/blob/main/README.md" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.vendor="Intechcore GmbH" \
      org.opencontainers.image.authors="Sergey Grigoriev <s.grigoriev@intechcore.com>"

# full-upgrade also takes updates that need a new dependency. The rebuild
# checks with the same plan, so a release always installs what it reported.
# hadolint ignore=DL3008
RUN apt-get update && \
    apt-get full-upgrade -y && \
    apt-get install -y --no-install-recommends \
        vim \
        mc \
        subversion \
        apache2 \
        libapache2-mod-svn \
        python3 \
        python3-ldap \
        ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    # Enable required Apache modules
    && a2enmod dav dav_svn ldap authnz_ldap headers rewrite \
    # Disable default site
    && a2dissite 000-default

# Create user
RUN groupadd -g 1000 subversion && \
    useradd -u 1000 -m -g subversion subversion

# Configure Apache to run as subversion and listen on 8080
RUN sed -i 's/export APACHE_RUN_USER=www-data/export APACHE_RUN_USER=subversion/' /etc/apache2/envvars && \
    sed -i 's/export APACHE_RUN_GROUP=www-data/export APACHE_RUN_GROUP=subversion/' /etc/apache2/envvars && \
    sed -i 's/Listen 80/Listen 8080/' /etc/apache2/ports.conf

# apache2ctl runs Apache without exec for "-D FOREGROUND", so its shell stays
# PID 1 and ignores the stop signal. Make it exec Apache. The grep fails the
# build when a new apache2ctl changes the line.
# hadolint ignore=SC2016
RUN sed -i 's|^    \$HTTPD \${APACHE_ARGUMENTS} "\$@"$|    exec $HTTPD ${APACHE_ARGUMENTS} "$@"|' /usr/sbin/apache2ctl && \
    grep -q '^    exec \$HTTPD \${APACHE_ARGUMENTS} "\$@"$' /usr/sbin/apache2ctl

# Create directories and set permissions
RUN mkdir -p /svn/repos /var/run/apache2 /var/lock/apache2 && \
    chown -R subversion:subversion /svn && \
    chown -R subversion:subversion /run/apache2 && \
    chown -R subversion:subversion /var/run/apache2 && \
    chown -R subversion:subversion /etc/apache2 && \
    chown -R subversion:subversion /var/log/apache2 && \
    chown -R subversion:subversion /var/lock/apache2 && \
    chown -R subversion:subversion /var/www/html

EXPOSE 8080

# The healthcheck asks Apache on loopback with a static binary, so the image
# needs no curl: https://github.com/intechcore/container-healthcheck
COPY --from=ghcr.io/intechcore/container-healthcheck:0.1.5@sha256:11b6d18f7aaf65f3fc34afc6fa7ff7a83570dee6f11e4cc913cc09ed06ebbef4 \
    /container-healthcheck /usr/local/bin/container-healthcheck
ENV HEALTHCHECK_PORT=8080 \
    HEALTHCHECK_PATH=/
HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
    CMD ["container-healthcheck"]

# Build metadata and the base image the build started from, passed in by the
# release workflow. The weekly rebuild compares the base digest with the
# current upstream one.
ARG GIT_SHA=unknown
ARG BUILD_DATE=unknown
ARG BASE_IMAGE=unknown
ARG BASE_DIGEST=unknown
LABEL org.opencontainers.image.revision="${GIT_SHA}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.base.name="${BASE_IMAGE}" \
      org.opencontainers.image.base.digest="${BASE_DIGEST}"

# SIGWINCH is the graceful stop of Apache: running requests finish first.
STOPSIGNAL SIGWINCH

USER 1000:1000
ENTRYPOINT ["/usr/sbin/apache2ctl", "-D", "FOREGROUND"]
