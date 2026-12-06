import os
import re
from datetime import timedelta

from django.core.management.base import CommandError
from django.utils import timezone
from rest_framework_api_key.models import APIKey

ttl = re.fullmatch(r"([1-9][0-9]*)([mhd])", os.environ["API_KEY_TTL"])
if not ttl:
    raise CommandError("Set API_KEY_TTL to a positive duration such as 15m, 12h or 365d.")

now = timezone.now()
minutes_per_unit = {"m": 1, "h": 60, "d": 1440}
try:
    expiry_date = now + timedelta(minutes=int(ttl[1]) * minutes_per_unit[ttl[2]])
except (OverflowError, ValueError):
    raise CommandError("API_KEY_TTL is too large.") from None

timestamp = now.strftime("%Y%m%dT%H%M%SZ")
label = os.getenv("API_KEY_NAME", "").strip()
name = f"{label}-{timestamp}" if label else timestamp
if len(name) > 50:
    raise CommandError("API_KEY_NAME must be at most 33 characters before the timestamp.")

_, key = APIKey.objects.create_key(name=name, expiry_date=expiry_date)
print(key)
