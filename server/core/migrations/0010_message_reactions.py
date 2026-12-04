from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [("core", "0009_chat_stickers")]
    operations = [
        migrations.CreateModel(
            name="MessageReaction",
            fields=[
                ("id", models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name="ID")),
                ("sticker_id", models.CharField(max_length=36)),
                ("author", models.ForeignKey(on_delete=django.db.models.deletion.CASCADE, to="core.member")),
                ("message", models.ForeignKey(on_delete=django.db.models.deletion.CASCADE, related_name="reactions",
                                              to="core.message", to_field="id")),
            ],
            options={"constraints": [models.UniqueConstraint(fields=("message", "author"),
                                                             name="one_reaction_per_message_member")]},
        ),
    ]
