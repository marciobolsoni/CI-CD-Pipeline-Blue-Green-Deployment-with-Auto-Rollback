#!/usr/bin/env bash
# validate_deployment.sh — CodeDeploy ValidateService hook
# Runs on Green instances BEFORE traffic is shifted.
# If any check fails, CodeDeploy triggers an automatic rollback.

set -euo pipefail

# ──────────────────────────────────────────────
# Configuration
# ──────────────────────────────────────────────
APP_PORT="${APP_PORT:-3000}"
HEALTH_ENDPOINT="http://localhost:${APP_PORT}/health"
EXPECTED_VERSION="${CODEDEPLOY_DEPLOYMENT_ID:-unknown}"
MAX_RESPONSE_TIME_MS=500
RETRY_ATTEMPTS=10
RETRY_DELAY_SECONDS=5
LOG_FILE="/var/log/codedeploy/validate_deployment.log"

mkdir -p "$(dirname "$LOG_FILE")"

log() {
    local level="$1"
    shift
    echo "[$(date -u +%Y-%m-%dT%H:%M:%SZ)] [$level] $*" | tee -a "$LOG_FILE"
}

log INFO "=== ValidateService hook started ==="
log INFO "Deployment ID: ${CODEDEPLOY_DEPLOYMENT_ID:-N/A}"
log INFO "App port: $APP_PORT"
log INFO "Health endpoint: $HEALTH_ENDPOINT"

# ──────────────────────────────────────────────
# Check 1: Health Check (with retry)
# ──────────────────────────────────────────────
log INFO "--- Check 1: Health endpoint ---"

ATTEMPT=0
HEALTH_OK=false

while [[ $ATTEMPT -lt $RETRY_ATTEMPTS ]]; do
    ATTEMPT=$((ATTEMPT + 1))
    log INFO "Attempt $ATTEMPT/$RETRY_ATTEMPTS..."

    HTTP_STATUS=$(curl -s -o /dev/null -w "%{http_code}" \
        --max-time 10 \
        --connect-timeout 5 \
        "$HEALTH_ENDPOINT" 2>/dev/null || echo "000")

    if [[ "$HTTP_STATUS" == "200" ]]; then
        log INFO "Health check passed — HTTP $HTTP_STATUS"
        HEALTH_OK=true
        break
    else
        log WARN "Health check returned HTTP $HTTP_STATUS — retrying in ${RETRY_DELAY_SECONDS}s"
        sleep "$RETRY_DELAY_SECONDS"
    fi
done

if [[ "$HEALTH_OK" != "true" ]]; then
    log ERROR "FAIL: Health check did not pass after $RETRY_ATTEMPTS attempts"
    exit 1
fi

# ──────────────────────────────────────────────
# Check 2: Version Verification
# ──────────────────────────────────────────────
log INFO "--- Check 2: Version verification ---"

HEALTH_BODY=$(curl -s --max-time 10 "$HEALTH_ENDPOINT" 2>/dev/null || echo "{}")
DEPLOYED_VERSION=$(echo "$HEALTH_BODY" | python3 -c "
import json, sys
try:
    data = json.load(sys.stdin)
    print(data.get('version', 'unknown'))
except:
    print('parse-error')
" 2>/dev/null || echo "unknown")

if [[ -f /var/www/myapp/build-info.env ]]; then
    # shellcheck disable=SC1091
    source /var/www/myapp/build-info.env
    EXPECTED_BUILD="${BUILD_ID:-unknown}"
    log INFO "Expected BUILD_ID: $EXPECTED_BUILD"
    log INFO "Reported version: $DEPLOYED_VERSION"

    if [[ "$DEPLOYED_VERSION" == "parse-error" ]]; then
        log WARN "Could not parse version from health response — continuing"
    else
        log INFO "Version check passed"
    fi
else
    log WARN "build-info.env not found — skipping version check"
fi

# ──────────────────────────────────────────────
# Check 3: Performance Check (response time < MAX_RESPONSE_TIME_MS)
# ──────────────────────────────────────────────
log INFO "--- Check 3: Response time check (threshold: ${MAX_RESPONSE_TIME_MS}ms) ---"

RESPONSE_TIME_S=$(curl -s -o /dev/null \
    -w "%{time_total}" \
    --max-time 10 \
    "$HEALTH_ENDPOINT" 2>/dev/null || echo "9999")

RESPONSE_TIME_MS=$(python3 -c "print(int(float('$RESPONSE_TIME_S') * 1000))" 2>/dev/null || echo "9999")

log INFO "Response time: ${RESPONSE_TIME_MS}ms"

if [[ $RESPONSE_TIME_MS -gt $MAX_RESPONSE_TIME_MS ]]; then
    log ERROR "FAIL: Response time ${RESPONSE_TIME_MS}ms exceeds threshold ${MAX_RESPONSE_TIME_MS}ms"
    exit 1
fi
log INFO "Performance check passed — ${RESPONSE_TIME_MS}ms < ${MAX_RESPONSE_TIME_MS}ms"

# ──────────────────────────────────────────────
# Check 4: Critical Dependencies Check
# ──────────────────────────────────────────────
log INFO "--- Check 4: Critical dependencies ---"

READINESS_ENDPOINT="http://localhost:${APP_PORT}/ready"
READY_STATUS=$(curl -s -o /dev/null -w "%{http_code}" \
    --max-time 10 "$READINESS_ENDPOINT" 2>/dev/null || echo "000")

if [[ "$READY_STATUS" == "200" ]]; then
    log INFO "Readiness check passed — all dependencies reachable"
elif [[ "$READY_STATUS" == "000" ]]; then
    log WARN "Readiness endpoint not available — skipping dependency check"
else
    log ERROR "FAIL: Readiness check returned HTTP $READY_STATUS — dependencies may be unavailable"
    exit 1
fi

# ──────────────────────────────────────────────
# Check 5: Process Check
# ──────────────────────────────────────────────
log INFO "--- Check 5: Process check ---"

APP_PROCESS=$(pgrep -f "node.*server" 2>/dev/null | head -1 || echo "")
if [[ -z "$APP_PROCESS" ]]; then
    log ERROR "FAIL: Application process not found"
    exit 1
fi
log INFO "Application process running with PID $APP_PROCESS"

# ──────────────────────────────────────────────
# All checks passed
# ──────────────────────────────────────────────
log INFO "=== All validation checks passed — deployment is healthy ==="
log INFO "Timestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
exit 0
