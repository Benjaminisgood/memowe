from django.db import migrations, models


def invalidate_snapshots(apps, database, cards):
    spaces = apps.get_model("core", "Space").objects.using(database)
    affected_spaces = cards.values_list("message__space_id", flat=True)
    spaces.filter(pk__in=affected_spaces).update(content_version=models.F("content_version") + 1)


def link_journal_lines(apps, schema_editor):
    database = schema_editor.connection.alias
    cards = apps.get_model("core", "ChatMemoryCard").objects.using(database).exclude(journal_id=None)
    contributions = apps.get_model("core", "Contribution").objects.using(database)
    for card in cards.iterator():
        for author, text in card.answers.items():
            authored = contributions.filter(activity_id=card.journal_id, author_id=author)
            matches = list(authored.filter(text=text, asset_id=None, withdrawn=False).values_list("pk", flat=True)[:2])
            if len(matches) == 1 and not authored.filter(withdrawn=True).exists():
                contributions.filter(pk=matches[0]).update(memory_card_id=card.pk)
        # The journal is now the authoritative copy. Ambiguous legacy entries
        # stay in their journal without being attributed to the card.
        cards.filter(pk=card.pk).update(answers={})
    invalidate_snapshots(apps, database, cards)


def restore_card_lines(apps, schema_editor):
    database = schema_editor.connection.alias
    cards = apps.get_model("core", "ChatMemoryCard").objects.using(database).exclude(journal_id=None)
    contributions = apps.get_model("core", "Contribution").objects.using(database)
    for card in cards.iterator():
        signed = contributions.filter(memory_card_id=card.pk, withdrawn=False).values_list("author_id", "text")
        cards.filter(pk=card.pk).update(answers={str(author): text for author, text in signed})
    invalidate_snapshots(apps, database, cards)


class Migration(migrations.Migration):
    dependencies = [("core", "0016_agent_edit_notices")]
    operations = [
        migrations.AddField(
            "contribution", "memory_card",
            models.ForeignKey(null=True, on_delete=models.SET_NULL, related_name="journal_lines", to="core.chatmemorycard"),
        ),
        migrations.AddConstraint(
            "contribution", models.UniqueConstraint(fields=["memory_card", "author"], name="one_collected_line_per_member"),
        ),
        migrations.RunPython(link_journal_lines, restore_card_lines),
    ]
