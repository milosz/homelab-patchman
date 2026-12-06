#!/bin/bash

set -euo pipefail

role="${1:-web}"
if [ "$#" -gt 0 ]; then
    shift
fi

case "$role" in
    init)
        if [[ "$EUID" -eq 0 ]]; then
            find /var/lib/patchman /srv/patchman/run/static -xdev \
                \( ! -user patchman -o ! -group patchman \) \
                -exec chown --no-dereference patchman:patchman {} +
            exec gosu patchman:patchman "$0" init "$@"
        fi

        echo "Running database migrations..."
        patchman-manage migrate --noinput

        echo "Collecting static files..."
        patchman-manage collectstatic --noinput
        ;;
    web)
        echo "Starting gunicorn..."
        exec gunicorn patchman.wsgi:application \
            --bind "0.0.0.0:8000" \
            --workers "${GUNICORN_WORKERS:-3}" \
            --timeout "${GUNICORN_TIMEOUT:-120}" \
            --access-logfile "${GUNICORN_ACCESS_LOG:--}" \
            --error-logfile "${GUNICORN_ERROR_LOG:--}"
        ;;
    worker)
        echo "Starting Celery worker..."
        exec celery -A patchman worker \
            --hostname "celery@${HOSTNAME}" \
            --loglevel "${CELERY_LOG_LEVEL:-info}" \
            --concurrency "${CELERY_CONCURRENCY:-2}"
        ;;
    beat)
        echo "Starting Celery beat..."
        exec celery -A patchman beat \
            --loglevel "${CELERY_LOG_LEVEL:-info}" \
            --pidfile "${CELERY_BEAT_PIDFILE:-/tmp/celerybeat.pid}" \
            --schedule "${CELERY_BEAT_SCHEDULE_FILE:-/tmp/celerybeat-schedule}"
        ;;
    *)
        exec "$role" "$@"
        ;;
esac
