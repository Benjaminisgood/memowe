from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("core", "0015_chat_source_links")]
    operations = [
        migrations.AddField("message", "is_edit_notice", models.BooleanField(default=False)),
    ]
