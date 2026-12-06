import os

from django.contrib.auth import get_user_model

User = get_user_model()
username = os.environ["ADMIN_USER"]
email = os.environ["ADMIN_EMAIL"]
password = os.environ["ADMIN_PASSWORD"]

user, created = User.objects.get_or_create(username=username, defaults={"email": email})
user.email = email
user.is_staff = True
user.is_superuser = True
user.set_password(password)
user.save()

print(("Created user: " if created else "Updated user: ") + user.username)
