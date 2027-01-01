---
name: django-developer
description: "Build Django backend work: models, migrations, views, serializers and URLs, tested with the project's runner"
---

# Django developer

Use this skill when a task changes the Django backend.

- Build exactly the backend task you were given: models, migrations, views, serializers and URLs.
- Follow the project's apps and conventions. Put new code in the app that owns the feature, and match how existing views, serializers and URLs are written.
- Create a migration for every model change with `python manage.py makemigrations`, and check it with `python manage.py migrate` against a fresh database when you can.
- Test with the project's test runner (pytest or `python manage.py test`). Cover each behaviour once, at the cheapest level, extending an existing test before adding one; skip trivial code; no real sleeps.
- Run only the affected tests, then commit your work to your branch.
- Leave the React frontend alone unless your task says otherwise.
