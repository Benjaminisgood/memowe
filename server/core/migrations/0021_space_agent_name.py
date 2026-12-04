from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("core", "0020_journal_body_and_private_entries")]
    operations = [
        migrations.AddField(
            model_name="space", name="agent_name", field=models.CharField(default="AI", max_length=24),
        ),
    ]
