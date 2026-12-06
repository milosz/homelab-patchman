# Django settings for patchman project.

import os


def _env_list(name, default=""):
    return [item.strip() for item in os.getenv(name, default).split(",") if item.strip()]


DEBUG = os.getenv("PATCHMAN_DEBUG", "false").lower() in ("1", "true", "yes", "on")

ADMINS = (
    (
        os.environ.get("ADMIN_USER", "Your Name"),
        os.environ.get("ADMIN_EMAIL", "you@example.com"),
    ),
)

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ["POSTGRES_DB"],
        "USER": os.environ["POSTGRES_APP_USER"],
        "PASSWORD": os.environ["POSTGRES_APP_PASSWORD"],
        "HOST": os.environ.get("POSTGRES_HOST", "postgres"),
        "PORT": os.environ.get("POSTGRES_PORT", "5432"),
    }
}


# Local time zone for this installation. Choices can be found here:
# http://en.wikipedia.org/wiki/List_of_tz_zones_by_name
TIME_ZONE = os.getenv("PATCHMAN_TIME_ZONE", "Europe/Warsaw")

# Language code for this installation. All choices can be found here:
# http://www.i18nguy.com/unicode/language-identifiers.html
LANGUAGE_CODE = os.getenv("PATCHMAN_LANGUAGE_CODE", "en-us")

# Create a unique string here, and don't share it with anybody.
SECRET_KEY = os.environ.get("SECRET_KEY", "")

# Add each hostname clients use to reach Patchman.
# patchman-proxy is used by make send-report inside the Compose network.
ALLOWED_HOSTS = ["127.0.0.1", "localhost", "patchman-proxy"]
ALLOWED_HOSTS += _env_list("PATCHMAN_ALLOWED_HOSTS")

# Maximum number of mirrors to add or refresh per repo
MAX_MIRRORS = int(os.getenv("PATCHMAN_MAX_MIRRORS", "2"))

# Maximum number of failures before disabling a mirror, set to -1 to never disable mirrors
MAX_MIRROR_FAILURES = int(os.getenv("PATCHMAN_MAX_MIRROR_FAILURES", "14"))

# Number of days to wait before raising that a host has not reported
DAYS_WITHOUT_REPORT = int(os.getenv("PATCHMAN_DAYS_WITHOUT_REPORT", "14"))

# list of errata sources to update, remove unwanted ones to improve performance
ERRATA_OS_UPDATES = _env_list("PATCHMAN_ERRATA_OS_UPDATES", "ubuntu,debian")

# list of Alma Linux releases to update
ALMA_RELEASES = [int(release) for release in _env_list("PATCHMAN_ALMA_RELEASES", "8,9,10")]

# list of Debian Linux releases to update
DEBIAN_CODENAMES = _env_list("PATCHMAN_DEBIAN_CODENAMES", "bookworm,trixie")

# list of Ubuntu Linux releases to update
UBUNTU_CODENAMES = _env_list("PATCHMAN_UBUNTU_CODENAMES", "jammy,noble,resolute")

# Whether to run patchman under the gunicorn web server.
# Enabled by default in this container; whitenoise serves the static files.
RUN_GUNICORN = os.environ.get('RUN_GUNICORN', 'true').lower() in ('1', 'true', 'yes', 'on')

CACHES = {
    'default': {
        'BACKEND': 'django.core.cache.backends.redis.RedisCache',
        'LOCATION': os.getenv("PATCHMAN_CACHE_URL", "redis://valkey:6379/0"),
    }
}
# Set the default timeout to e.g. 30 seconds to enable UI caching
# Note that the UI results may be out of date for this amount of time
CACHE_MIDDLEWARE_SECONDS = int(os.getenv("PATCHMAN_CACHE_MIDDLEWARE_SECONDS", "0"))

from datetime import timedelta  # noqa

from celery.schedules import crontab  # noqa

CELERY_BEAT_SCHEDULE = {
    'process_all_unprocessed_reports': {
        'task': 'reports.tasks.process_reports',
        'schedule': crontab(minute='*/5'),
     },
    'refresh_repos_daily': {
        'task': 'repos.tasks.refresh_repos',
        'schedule': crontab(hour=4, minute=00),
    },
    'update_errata_cves_cwes_every_12_hours': {
        'task': 'errata.tasks.update_errata_and_cves',
        'schedule': timedelta(hours=12),
    },
    'run_database_maintenance_daily': {
        'task': 'util.tasks.clean_database',
        'schedule': crontab(hour=6, minute=00),
    },
    'remove_old_reports': {
        'task': 'reports.tasks.remove_reports_with_no_hosts',
        'schedule': timedelta(days=7),
    },
    'find_host_updates': {
        'task': 'hosts.tasks.find_all_host_updates_homogenous',
        'schedule': timedelta(hours=24),
    },
}

LOGGING = {
    'version': 1,
    'disable_existing_loggers': False,
    'handlers': {
        'console': {
            'class': 'logging.StreamHandler',
        },
    },
    'root': {
        'handlers': ['console'],
    },
    'loggers': {
        'urllib3': {'level': 'WARNING', 'handlers': ['console'], 'propagate': False},
        'git': {'level': 'WARNING', 'handlers': ['console'], 'propagate': False},
        'version_utils': {'level': 'WARNING', 'handlers': ['console'], 'propagate': False},
        'celery': {'level': 'WARNING', 'handlers': ['console'], 'propagate': False},
    }
}

CELERY_BROKER_URL = os.getenv("CELERY_BROKER_URL", "redis://valkey:6379/1")

_http_port = os.getenv("PATCHMAN_HTTP_PORT", "8080")
CSRF_TRUSTED_ORIGINS = [
    f"http://127.0.0.1:{_http_port}",
    f"http://localhost:{_http_port}",
]
CSRF_TRUSTED_ORIGINS += _env_list("PATCHMAN_CSRF_TRUSTED_ORIGINS")
