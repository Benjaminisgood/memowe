from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("core", "0021_space_agent_name")]

    operations = [
        migrations.AddField(model_name="message", name="edit_version",
                            field=models.PositiveIntegerField(default=0)),
        migrations.AddField(model_name="message", name="edited_at",
                            field=models.DateTimeField(null=True)),
    ]
