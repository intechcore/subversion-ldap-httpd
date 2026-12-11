#!/bin/bash
set -euo pipefail

# Tests for subversion-ldap-httpd Docker image.
# Includes structural checks (image, modules, user) and end-to-end integration tests.
#
# Usage: ./tests/integration/test-integration.sh [IMAGE_NAME:TAG]
#
# Requires: docker compose, curl (svn commands run inside the container)

IMAGE="${1:-subversion-ldap-httpd:1.14.5}"
IMAGE_NAME="${IMAGE%%:*}"
IMAGE_TAG="${IMAGE##*:}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BASE_URL="http://localhost:${SVN_TEST_PORT:-18080}"
# URL for svn commands inside the container (Apache listens on 8080)
CONTAINER="svn-integration-test"
INTERNAL_URL="http://localhost:8080"
PASS=0
FAIL=0
TOTAL=26

cleanup() {
    echo ""
    echo "--- Cleanup ---"
    cd "$SCRIPT_DIR"
    IMAGE_NAME="$IMAGE_NAME" IMAGE_TAG="$IMAGE_TAG" docker compose down -v 2>/dev/null || true
}
trap cleanup EXIT

pass() {
    PASS=$((PASS + 1))
    echo "  PASS: $1"
}

fail() {
    FAIL=$((FAIL + 1))
    echo "  FAIL: $1"
}

wait_for_service() {
    local url="$1"
    local timeout="${2:-30}"
    for _i in $(seq 1 "$timeout"); do
        if curl -sf "$url" > /dev/null 2>&1; then
            return 0
        fi
        sleep 1
    done
    echo "  Service did not become ready within ${timeout}s"
    docker compose -f "$SCRIPT_DIR/docker-compose.yml" logs 2>&1 | tail -20 | sed 's/^/    /'
    return 1
}

# Run with the platform of the image. Otherwise docker warns on stderr when an
# arm64 image runs under emulation, and the warning ends up in the output.
PLATFORM=$(docker image inspect -f '{{.Os}}/{{.Architecture}}' "$IMAGE" 2>/dev/null || echo "")

echo "=== Tests for $IMAGE ==="
echo ""

# ============================================================
# Structural checks (no running container needed)
# ============================================================

# --- Test 1: Image exists ---
echo "[1/$TOTAL] Image exists"
if docker image inspect "$IMAGE" > /dev/null 2>&1; then
    pass "Image $IMAGE found"
else
    fail "Image $IMAGE not found — build it first"
    echo ""
    echo "=== Results: $PASS passed, $FAIL failed ==="
    exit 1
fi

# --- Test 2: Apache modules loaded ---
# Contract: Apache HTTPD with mod_dav_svn
echo "[2/$TOTAL] Required Apache modules enabled"
MODULES_OUTPUT=$(docker run --rm ${PLATFORM:+--platform "$PLATFORM"} --entrypoint "" "$IMAGE" apache2ctl -M 2>&1) || true
ALL_FOUND=true
for mod in dav_module dav_svn_module ldap_module authnz_ldap_module; do
    if ! grep -q "$mod" <<< "$MODULES_OUTPUT"; then
        ALL_FOUND=false
        fail "Module $mod not found"
    fi
done
if $ALL_FOUND; then
    pass "All required modules enabled (dav, dav_svn, ldap, authnz_ldap)"
fi

# --- Test 3: Runs as non-root ---
# Contract: Runs as non-root user (subversion:1000)
echo "[3/$TOTAL] Runs as non-root user"
RUN_USER=$(docker run --rm ${PLATFORM:+--platform "$PLATFORM"} --entrypoint "" "$IMAGE" id -un 2>&1)
if [[ "$RUN_USER" = "subversion" ]]; then
    pass "Runs as user 'subversion'"
else
    fail "Expected user 'subversion', got '$RUN_USER'"
fi

# --- Test 4: HEALTHCHECK runs container-healthcheck ---
# Contract: Health check with container-healthcheck, no curl in the image
echo "[4/$TOTAL] HEALTHCHECK runs container-healthcheck"
HC=$(docker inspect --format='{{json .Config.Healthcheck.Test}}' "$IMAGE" 2>/dev/null || echo "")
if [[ "$HC" = '["CMD","container-healthcheck"]' ]]; then
    pass "HEALTHCHECK is $HC"
else
    fail "HEALTHCHECK is '$HC', expected [\"CMD\",\"container-healthcheck\"]"
fi

# --- Test 20: the healthcheck binary is present ---
echo "[20/$TOTAL] container-healthcheck binary present"
if HC_VERSION=$(docker run --rm ${PLATFORM:+--platform "$PLATFORM"} --entrypoint "" "$IMAGE" container-healthcheck --version 2>&1); then
    pass "container-healthcheck $HC_VERSION"
else
    fail "container-healthcheck does not run: $HC_VERSION"
fi

# --- Test 21: no curl in the image ---
echo "[21/$TOTAL] curl is not in the image"
if docker run --rm ${PLATFORM:+--platform "$PLATFORM"} --entrypoint "" "$IMAGE" sh -c 'command -v curl' > /dev/null 2>&1; then
    fail "curl is in the image"
else
    pass "curl is not in the image"
fi

# --- Test 5: Subversion binary present ---
# Contract: Apache Subversion 1.14.5
echo "[5/$TOTAL] Subversion binaries present"
if docker run --rm ${PLATFORM:+--platform "$PLATFORM"} --entrypoint "" "$IMAGE" svn --version --quiet > /dev/null 2>&1; then
    SVN_VER=$(docker run --rm ${PLATFORM:+--platform "$PLATFORM"} --entrypoint "" "$IMAGE" svn --version --quiet 2>&1)
    pass "svn $SVN_VER is installed"
else
    fail "svn binary not found"
fi

# --- Tests 24-26: the rebuild check of the runtime packages ---
# .github/scripts/runtime-package-updates.sh runs in the image. A stub
# apt-get stands in for the network, so the output is known.
check_packages() {
    docker run --rm ${PLATFORM:+--platform "$PLATFORM"} --user 0 --entrypoint "" \
        -v "$SCRIPT_DIR/../../.github/scripts:/scripts:ro" \
        -v "$SCRIPT_DIR/fixtures/apt:/stub:ro" \
        -e PATH=/stub:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
        "$@" "$IMAGE" /scripts/runtime-package-updates.sh
}

echo "[24/$TOTAL] Rebuild check watches the packages of the running server"
if OUT=$(check_packages -e APT_PLAN=plan-none 2>"$SCRIPT_DIR/.packages.err"); then
    WATCHED=" $(sed -n 's/^Packages of the running server: //p' "$SCRIPT_DIR/.packages.err") "
    MISSING=""
    for pkg in apache2 apache2-bin libapache2-mod-svn libsvn1 libldap2 libssl3t64; do
        [[ "$WATCHED" == *" $pkg "* ]] || MISSING="$MISSING $pkg"
    done
    EXTRA=""
    for pkg in subversion python3 python3-ldap; do
        [[ "$WATCHED" != *" $pkg "* ]] || EXTRA="$EXTRA $pkg"
    done
    if [[ -z "$MISSING" && -z "$EXTRA" && -z "$OUT" ]]; then
        pass "watches httpd, its modules and libraries, reports nothing without updates"
    else
        fail "missing:${MISSING:- none}, extra:${EXTRA:- none}, output: ${OUT:-none}"
    fi
else
    fail "the check failed: $(cat "$SCRIPT_DIR/.packages.err")"
fi
rm -f "$SCRIPT_DIR/.packages.err"

echo "[25/$TOTAL] Rebuild check reports only upgrades of watched packages"
OUT=$(check_packages -e APT_PLAN=plan-updates 2>/dev/null || echo "exit $?")
if [[ "$OUT" = "apache2-bin 2.4.71-1~deb13u1 -> 2.4.72-1~deb13u1" ]]; then
    pass "reports apache2-bin, skips python3, which serves no request"
else
    fail "unexpected output: $OUT"
fi

echo "[26/$TOTAL] Rebuild check fails when apt cannot update"
if check_packages -e APT_UPDATE_FAILS=1 > /dev/null 2>&1; then
    fail "a failed apt-get update looked like no updates"
else
    pass "a failed apt-get update fails the check"
fi

# --- Test 23: docker stop ends Apache gracefully ---
# Contract: Stops gracefully on docker stop (SIGWINCH)
# A shell as PID 1 ignores the stop signal, and docker then kills the
# container with exit code 137. Check the image entrypoint and the form that
# overrides it with a shell which execs apache2ctl.
echo "[23/$TOTAL] docker stop ends Apache gracefully"
STOP_SIGNAL=$(docker inspect --format='{{.Config.StopSignal}}' "$IMAGE" 2>/dev/null || echo "")
if [[ "$STOP_SIGNAL" = "SIGWINCH" ]]; then
    pass "STOPSIGNAL is SIGWINCH"
else
    fail "STOPSIGNAL is '$STOP_SIGNAL', expected SIGWINCH"
fi
for mode in image shell; do
    STOP_NAME="svn-stop-test-$mode"
    docker rm -f "$STOP_NAME" > /dev/null 2>&1 || true
    if [[ "$mode" = "image" ]]; then
        docker run -d --name "$STOP_NAME" ${PLATFORM:+--platform "$PLATFORM"} "$IMAGE" > /dev/null
    else
        docker run -d --name "$STOP_NAME" ${PLATFORM:+--platform "$PLATFORM"} \
            --entrypoint /bin/bash "$IMAGE" -c 'exec /usr/sbin/apache2ctl -D FOREGROUND' > /dev/null
    fi
    for _i in $(seq 1 30); do
        docker exec "$STOP_NAME" test -s /var/run/apache2/apache2.pid 2> /dev/null && break
        sleep 1
    done
    PID1=$(docker exec "$STOP_NAME" cat /proc/1/comm 2> /dev/null || echo "")
    docker stop -t 10 "$STOP_NAME" > /dev/null
    STOP_CODE=$(docker inspect --format='{{.State.ExitCode}}' "$STOP_NAME")
    docker rm "$STOP_NAME" > /dev/null
    if [[ "$PID1" = "apache2" ]] && [[ "$STOP_CODE" = "0" ]]; then
        pass "$mode entrypoint: Apache is PID 1 and stops with exit code 0"
    else
        fail "$mode entrypoint: PID 1 is '$PID1', exit code $STOP_CODE (expected apache2 and 0)"
    fi
done

# ============================================================
# Integration tests (container with test fixtures)
# ============================================================

echo ""
echo "Starting test environment..."
cd "$SCRIPT_DIR"
IMAGE_NAME="$IMAGE_NAME" IMAGE_TAG="$IMAGE_TAG" docker compose up -d

echo "Waiting for Apache to be ready..."
if ! wait_for_service "$BASE_URL" 30; then
    fail "Apache did not start"
    echo ""
    echo "=== Results: $PASS passed, $FAIL failed ==="
    exit 1
fi
echo ""

# --- Test 22: the running container turns healthy ---
echo "[22/$TOTAL] The healthcheck reports the container healthy"
HEALTH="starting"
for _i in $(seq 1 30); do
    HEALTH=$(docker inspect --format='{{.State.Health.Status}}' "$CONTAINER" 2>/dev/null || echo "missing")
    [[ "$HEALTH" = "starting" ]] || break
    sleep 1
done
HEALTH_LOG=$(docker inspect --format='{{range .State.Health.Log}}{{.Output}}{{end}}' "$CONTAINER" 2>/dev/null || echo "")
if [[ "$HEALTH" = "healthy" ]] && [[ "$HEALTH_LOG" == *"200 OK"* ]]; then
    pass "healthy, Apache answered 200 OK"
else
    fail "health is '$HEALTH', log: $HEALTH_LOG"
fi

# --- Test 6: Welcome page ---
echo "[6/$TOTAL] Welcome page returns HTTP 200"
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" "$BASE_URL/")
if [[ "$HTTP_CODE" = "200" ]]; then
    pass "GET / returns 200"
else
    fail "GET / returns $HTTP_CODE (expected 200)"
fi

# --- Test 7: SVNListParentPath listing ---
echo "[7/$TOTAL] SVNListParentPath listing"
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -u alice:password-alice "$BASE_URL/alpha-project/")
if [[ "$HTTP_CODE" = "200" ]]; then
    BODY=$(curl -s -u alice:password-alice "$BASE_URL/alpha-project/")
    if grep -q "src" <<< "$BODY"; then
        pass "SVNListParentPath shows repositories (found 'src')"
    else
        fail "SVNListParentPath listing missing expected repos"
    fi
else
    fail "SVNListParentPath returns $HTTP_CODE (expected 200)"
fi

# --- Test 8: Authentication required (401 without creds) ---
echo "[8/$TOTAL] Authentication required"
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" "$BASE_URL/alpha-project/")
if [[ "$HTTP_CODE" = "401" ]]; then
    pass "Unauthenticated access returns 401"
else
    fail "Unauthenticated access returns $HTTP_CODE (expected 401)"
fi

# Helper: run svn inside the container
dsvn() {
    docker exec "$CONTAINER" svn --non-interactive --trust-server-cert-failures=unknown-ca "$@"
}

# --- Test 9: svn checkout ---
echo "[9/$TOTAL] svn checkout"
if dsvn checkout --username alice --password password-alice \
    "$INTERNAL_URL/alpha-project/src" /tmp/alpha-src > /dev/null 2>&1; then
    pass "svn checkout alpha-project/src"
else
    fail "svn checkout alpha-project/src failed"
fi

# --- Test 10: svn commit ---
echo "[10/$TOTAL] svn commit (alice writes to alpha-project)"
if docker exec "$CONTAINER" test -d /tmp/alpha-src; then
    docker exec "$CONTAINER" sh -c 'echo "test content" > /tmp/alpha-src/testfile.txt'
    docker exec "$CONTAINER" svn add /tmp/alpha-src/testfile.txt > /dev/null 2>&1
    if dsvn commit --username alice --password password-alice \
        -m "Integration test commit" /tmp/alpha-src > /dev/null 2>&1; then
        pass "svn commit as alice (admin) succeeds"
    else
        fail "svn commit as alice (admin) failed"
    fi
else
    fail "svn commit skipped (checkout failed)"
fi

# --- Test 11: svn list ---
echo "[11/$TOTAL] svn list"
LIST_OUTPUT=$(dsvn list --username alice --password password-alice \
    "$INTERNAL_URL/alpha-project/src" 2>&1)
if grep -q "testfile.txt" <<< "$LIST_OUTPUT"; then
    pass "svn list shows committed file"
else
    fail "svn list does not show testfile.txt"
fi

# --- Test 12: svn info ---
echo "[12/$TOTAL] svn info"
INFO_OUTPUT=$(dsvn info --username alice --password password-alice \
    "$INTERNAL_URL/alpha-project/src" 2>&1)
if grep -q "Revision:" <<< "$INFO_OUTPUT"; then
    pass "svn info returns revision info"
else
    fail "svn info did not return expected data"
fi

# --- Test 13: Authz — bob can read alpha-project ---
echo "[13/$TOTAL] Authz: bob (dev) reads alpha-project"
if dsvn list --username bob --password password-bob \
    "$INTERNAL_URL/alpha-project/src" > /dev/null 2>&1; then
    pass "bob can read alpha-project/src"
else
    fail "bob cannot read alpha-project/src (expected access)"
fi

# --- Test 14: Authz — charlie can read alpha-project but not write ---
echo "[14/$TOTAL] Authz: charlie (viewer) reads but cannot write alpha-project"
CHARLIE_READ=false
if dsvn list --username charlie --password password-charlie \
    "$INTERNAL_URL/alpha-project/src" > /dev/null 2>&1; then
    CHARLIE_READ=true
fi

# Checkout as charlie, try to commit
dsvn checkout --username charlie --password password-charlie \
    "$INTERNAL_URL/alpha-project/src" /tmp/charlie-src > /dev/null 2>&1 || true
docker exec "$CONTAINER" sh -c 'echo "charlie test" > /tmp/charlie-src/charlie-test.txt' 2>/dev/null || true
docker exec "$CONTAINER" svn add /tmp/charlie-src/charlie-test.txt > /dev/null 2>&1 || true
CHARLIE_WRITE=true
if ! dsvn commit --username charlie --password password-charlie \
    -m "Should fail" /tmp/charlie-src > /dev/null 2>&1; then
    CHARLIE_WRITE=false
fi

if $CHARLIE_READ && ! $CHARLIE_WRITE; then
    pass "charlie can read but not write alpha-project"
elif ! $CHARLIE_READ; then
    fail "charlie cannot read alpha-project (expected read access)"
else
    fail "charlie can write to alpha-project (expected read-only)"
fi

# --- Test 15: Authz — charlie denied access to beta-project ---
echo "[15/$TOTAL] Authz: charlie denied access to beta-project"
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -u charlie:password-charlie "$BASE_URL/beta-project/docs/")
if [[ "$HTTP_CODE" = "403" ]]; then
    pass "charlie gets 403 on beta-project"
else
    fail "charlie gets $HTTP_CODE on beta-project (expected 403)"
fi

# --- Test 16: WebDAV — OPTIONS returns DAV header, PROPFIND returns 207 ---
echo "[16/$TOTAL] WebDAV: OPTIONS and PROPFIND"
DAV_HEADER=$(curl -s -I -u alice:password-alice -X OPTIONS "$BASE_URL/alpha-project/src/" 2>&1 | grep -i "^DAV:" || echo "")
if [[ -n "$DAV_HEADER" ]]; then
    pass "OPTIONS returns DAV header"
else
    fail "OPTIONS does not return DAV header"
fi

PROPFIND_CODE=$(curl -s -o /dev/null -w "%{http_code}" -u alice:password-alice -X PROPFIND \
    -H "Depth: 0" "$BASE_URL/alpha-project/src/")
if [[ "$PROPFIND_CODE" = "207" ]]; then
    pass "PROPFIND returns 207 Multi-Status"
else
    fail "PROPFIND returns $PROPFIND_CODE (expected 207)"
fi

# --- Test 17: Multi-repo isolation ---
echo "[17/$TOTAL] Multi-repo isolation"
# Verify bob can access beta-project listing and alpha-project content is not there
BETA_LISTING=$(curl -s -u bob:password-bob "$BASE_URL/beta-project/" 2>&1)
if grep -q "docs" <<< "$BETA_LISTING"; then
    # Verify beta-project/docs repo has no alpha-project content
    BETA_DOCS=$(dsvn list --username bob --password password-bob \
        "$INTERNAL_URL/beta-project/docs" 2>&1) || BETA_DOCS=""
    if grep -q "testfile.txt" <<< "$BETA_DOCS"; then
        fail "alpha-project content leaked into beta-project"
    else
        pass "Repos are isolated (beta-project has no alpha-project content)"
    fi
else
    fail "beta-project listing does not contain expected repos"
fi

# --- Test 18: LDAP authentication ---
# Contract: LDAP authentication support (mod_ldap)
echo "[18/$TOTAL] LDAP authentication (mod_ldap against OpenLDAP)"
# The LDAP server loads its bootstrap data after it starts: wait up to 30s.
LDAP_OK=false
for _i in $(seq 1 30); do
    if dsvn list --username dave --password password-dave "$INTERNAL_URL/delta-ldap" > /dev/null 2>&1; then
        LDAP_OK=true
        break
    fi
    sleep 1
done
if [[ "$LDAP_OK" = "true" ]]; then
    pass "LDAP user dave can read delta-ldap"
else
    fail "LDAP user dave cannot read delta-ldap"
fi
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -u dave:wrong-password "$BASE_URL/delta-ldap/")
if [[ "$HTTP_CODE" = "401" ]]; then
    pass "Wrong LDAP password returns 401"
else
    fail "Wrong LDAP password returns $HTTP_CODE (expected 401)"
fi

# --- Test 19: python-ldap ---
# Contract: Python 3 with python-ldap for LDAP sync scripts
echo "[19/$TOTAL] Python 3 with python-ldap"
if PYLDAP=$(docker run --rm ${PLATFORM:+--platform "$PLATFORM"} --entrypoint "" "$IMAGE" \
        python3 -c 'import ldap; print(ldap.__version__)' 2>&1); then
    pass "python-ldap $PYLDAP imports"
else
    fail "python-ldap does not import: $PYLDAP"
fi

# --- Summary ---
echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="

if [[ "$FAIL" -gt 0 ]]; then
    exit 1
fi
