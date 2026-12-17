# subversion-ldap-httpd

[![CI](https://github.com/intechcore/subversion-ldap-httpd/actions/workflows/ci.yml/badge.svg)](https://github.com/intechcore/subversion-ldap-httpd/actions/workflows/ci.yml)
[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/intechcore/subversion-ldap-httpd/badge)](https://scorecard.dev/viewer/?uri=github.com/intechcore/subversion-ldap-httpd)
[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/14792/badge)](https://www.bestpractices.dev/projects/14792)
[![Release](https://img.shields.io/github/v/release/intechcore/subversion-ldap-httpd)](https://github.com/intechcore/subversion-ldap-httpd/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

[![Quality Gate Status](https://sonarcloud.io/api/project_badges/measure?project=intechcore_subversion-ldap-httpd&metric=alert_status)](https://sonarcloud.io/summary/new_code?id=intechcore_subversion-ldap-httpd)

Apache Subversion server with LDAP authentication on Debian 13.

## Quick Start

```yaml
# docker-compose.yml
services:
  subversion:
    # renovate: image=ghcr.io/intechcore/subversion-ldap-httpd
    image: ghcr.io/intechcore/subversion-ldap-httpd:1.14.5-25
    ports:
      - "8080:8080"
    volumes:
      - ./repos:/svn/repos
      - ./authz:/svn/authz
      - ./apache2.conf:/etc/apache2/apache2.conf:ro
```

## Features

- Apache Subversion 1.14.5
- Apache HTTPD with mod_dav_svn
- LDAP authentication support (mod_ldap)
- Python 3 with python-ldap for LDAP sync scripts
- Runs as non-root user (subversion:1000)
- Health check with container-healthcheck, no curl in the image
- Stops gracefully on docker stop (SIGWINCH)

## Configuration

Mount your configuration files:

| Path | Description |
|------|-------------|
| `/etc/apache2/apache2.conf` | Main Apache config |
| `/etc/apache2/sites-enabled/*.conf` | Virtual hosts / SVN locations |
| `/svn/authz/*.authz` | SVN authorization files |
| `/svn/repos/*` | SVN repositories |

`docker stop` sends `SIGWINCH`, the graceful stop of Apache. Running requests finish first.
Docker kills the container after 10 seconds. For long checkouts or commits, set a longer
`stop_grace_period` in the compose file, or pass `docker stop -t 60 <container>`.

## Building Locally

```bash
make build                    # builds subversion-ldap-httpd:1.14.5
make build IMAGE_TAG=1.14.5-2 # builds with custom tag
make test                     # build + run smoke tests
make lint                     # shellcheck + hadolint
make scan                     # build + trivy vulnerability scan
```

## Testing

`tests/contract.sh` checks that every feature and every configuration path in this README has
a test: a `# Contract:` comment next to the test, or a mount in the integration setup. CI runs
it in the lint job. The LDAP authentication test runs against a real OpenLDAP server
(`ghcr.io/intechcore/openldap`) with a test user.

The image ships no shell code of its own, only configuration, so there is no line coverage to
measure. SonarCloud analyzes the repository without it.

Tests verify image structure and end-to-end functionality (run automatically in CI):

```bash
make test    # build + run all tests (requires: docker compose, svn)
```

Checks image structure (modules, non-root user, healthcheck, svn binary), then starts a real Apache+SVN container with test repositories and verifies: checkout, commit, authz enforcement, WebDAV, and multi-repo isolation.

## Releasing New Versions

Releases are automatic, see [Automatic Releases](#automatic-releases). To release by hand, run the
**Release** workflow (`workflow_dispatch`). It builds and tests the image on amd64 and
arm64, each on its own job, pushes exactly the tested images, reads
the Subversion version from the image, and pushes `<version>-<n>` to ghcr.io. It signs that
image, then moves `<version>` and `latest` to it. `<n>` counts the builds for one Subversion
version. A release starts only from the head of `main`; it checks this before the build and again before it publishes. A run for an older commit ends without a
release, with a warning.

The release notes are written for people, not copied from the git log. They start with the
rebuild reason or the Subversion update, then the `CHANGELOG.md` entries added since the previous
release. A table lists Subversion, Apache HTTPD and the base image with its digest. The commits follow in a
collapsed block. `.github/scripts/release-notes.sh` writes them.

Pull requests and pushes to `main` run `ci.yml`: lint (ShellCheck, Hadolint, actionlint, zizmor,
`trivy config`), the integration tests on amd64 and arm64, and a Trivy scan of the image.
Trivy fails on CRITICAL findings and reports HIGH ones to a tracking issue. Only the run for the
head of `main` changes the issue.

### Verify an image

Each release carries signed attestations. The build provenance proves which workflow of this
repository built the image, and from which commit:

```sh
gh attestation verify oci://ghcr.io/intechcore/subversion-ldap-httpd:1.14.5-2 --owner intechcore
```

The SBOM (SPDX) lists the packages in the image. It belongs to the image of one platform, so
check it on the digest of that platform, from `docker buildx imagetools inspect`:

```sh
docker buildx imagetools inspect ghcr.io/intechcore/subversion-ldap-httpd:1.14.5-2
gh attestation verify oci://ghcr.io/intechcore/subversion-ldap-httpd@sha256:<platform digest> \
  --owner intechcore --predicate-type https://spdx.dev/Document/v2.3
```

### Automatic Releases

Every input change on `main` releases by itself. The image builds on `debian:trixie-slim` and installs Subversion and Apache with apt, so it pins no Subversion version of its own. Renovate updates the base digest when Debian rebuilds the tag. Debian also ships security fixes as package updates, which change no file in git.

The `Rebuild` workflow checks the published `latest` image. It runs every night, and on each push to `main` that changes the `Dockerfile`. It releases the next build (`1.14.5-1 → 1.14.5-2`) in these cases:

- The base image digest pinned in `FROM` differs from the `org.opencontainers.image.base.digest` label of the published image. A merged Renovate update releases without a manual step.
- Trivy finds fixable CRITICAL or HIGH vulnerabilities in Debian packages of the published image. A binary copied or downloaded in changes only with a new pinned version, which Renovate brings as an input change.
- apt has a newer version of a package of the running server: `apache2ctl`, httpd, the enabled modules and the libraries they link, such as `libssl3t64` or `libldap2`. Debian also ships fixes without a CVE that Trivy rates. Tools that serve no request, such as `svnadmin` or `python3`, do not count. `.github/scripts/runtime-package-updates.sh` lists the packages.
- The `Dockerfile` changed since the commit in the `org.opencontainers.image.revision` label of the published image.

One check and release runs at a time, so a burst of pushes never publishes the same change twice. A new Subversion from Debian gets the first build of its version, `-1`.

A rebuild runs without the layer cache, so apt installs current packages. The release notes state the reason, with the CVE, package and fixed version of each Trivy finding. A release takes the current `main`, so merged changes go out with it.

The base stays on the Debian 13 codename on purpose. `stable-slim` moves to the next Debian release without notice. Move to Debian 14 by changing `FROM`.

## Architecture

- Multi-arch: `linux/amd64`, `linux/arm64`
- Base image: `debian:trixie-slim`
- User: `subversion` (UID 1000)

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report vulnerabilities privately, see [SECURITY.md](SECURITY.md).

## Disclaimer

This image is provided "as is", without warranty of any kind, as the [LICENSE](LICENSE) states.
Use it at your own risk. Intechcore GmbH is not liable for damage from its use, as far as the law
allows. It is published free of charge, outside of any commercial offering, with no obligation to
support it. Security reports are welcome, see [SECURITY.md](SECURITY.md).

## License

MIT, see [LICENSE](LICENSE).
