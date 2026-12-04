import django.db.models.deletion
from django.db import migrations, models


def divide_existing_balance(apps, schema_editor):
    space_model = apps.get_model("core", "Space")
    member_model = apps.get_model("core", "Member")
    day_model = apps.get_model("core", "EarnedDay")
    redemption_model = apps.get_model("core", "Redemption")
    db = schema_editor.connection.alias
    for space_id in space_model.objects.using(db).values_list("id", flat=True).iterator():
        members = list(member_model.objects.using(db).filter(space_id=space_id).order_by("slot"))
        if not members:
            continue
        total = day_model.objects.using(db).filter(space_id=space_id).count()
        total -= 3 * redemption_model.objects.using(db).filter(space_id=space_id).count()
        if total < 0:
            raise ValueError("Existing shared wallet has a negative balance")
        share, remainder = divmod(total, len(members))
        for index, member in enumerate(members):
            member.coins = share + int(index < remainder)
        member_model.objects.using(db).bulk_update(members, ["coins"])


class Migration(migrations.Migration):

    dependencies = [
        ('core', '0006_landmark_glb'),
    ]

    operations = [
        migrations.AddField(
            model_name='member',
            name='coins',
            field=models.PositiveBigIntegerField(default=0),
        ),
        migrations.CreateModel(
            name='CoupleTask',
            fields=[
                ('id', models.UUIDField(primary_key=True, serialize=False)),
                ('title', models.CharField(max_length=100)),
                ('description', models.CharField(blank=True, max_length=1200)),
                ('withdrawn', models.BooleanField(default=False)),
                ('created_at', models.DateTimeField(auto_now_add=True)),
                ('reward', models.PositiveIntegerField()),
                ('completed_at', models.DateTimeField(null=True)),
                ('assignee', models.ForeignKey(null=True, on_delete=django.db.models.deletion.PROTECT, related_name='+', to='core.member')),
                ('author', models.ForeignKey(on_delete=django.db.models.deletion.PROTECT, to='core.member')),
                ('space', models.ForeignKey(on_delete=django.db.models.deletion.CASCADE, to='core.space')),
            ],
            options={
                'ordering': ('-created_at', 'id'),
                'abstract': False,
            },
        ),
        migrations.CreateModel(
            name='FeelingChange',
            fields=[
                ('id', models.UUIDField(primary_key=True, serialize=False)),
                ('amount', models.PositiveIntegerField()),
                ('reason', models.CharField(blank=True, max_length=500)),
                ('created_at', models.DateTimeField(auto_now_add=True)),
                ('author', models.ForeignKey(on_delete=django.db.models.deletion.PROTECT, to='core.member')),
                ('space', models.ForeignKey(on_delete=django.db.models.deletion.CASCADE, to='core.space')),
            ],
        ),
        migrations.CreateModel(
            name='MuseumExhibit',
            fields=[
                ('id', models.UUIDField(primary_key=True, serialize=False)),
                ('title', models.CharField(max_length=100)),
                ('description', models.CharField(blank=True, max_length=1200)),
                ('withdrawn', models.BooleanField(default=False)),
                ('created_at', models.DateTimeField(auto_now_add=True)),
                ('file_name', models.CharField(blank=True, max_length=180)),
                ('size', models.PositiveIntegerField(default=0)),
                ('sha256', models.CharField(blank=True, max_length=64)),
                ('content', models.BinaryField(null=True)),
                ('author', models.ForeignKey(on_delete=django.db.models.deletion.PROTECT, to='core.member')),
                ('space', models.ForeignKey(on_delete=django.db.models.deletion.CASCADE, to='core.space')),
            ],
            options={
                'ordering': ('-created_at', 'id'),
                'abstract': False,
            },
        ),
        migrations.CreateModel(
            name='ShopListing',
            fields=[
                ('id', models.UUIDField(primary_key=True, serialize=False)),
                ('title', models.CharField(max_length=100)),
                ('description', models.CharField(blank=True, max_length=1200)),
                ('withdrawn', models.BooleanField(default=False)),
                ('created_at', models.DateTimeField(auto_now_add=True)),
                ('price', models.PositiveIntegerField()),
                ('growth', models.PositiveIntegerField(default=0)),
                ('author', models.ForeignKey(on_delete=django.db.models.deletion.PROTECT, to='core.member')),
                ('space', models.ForeignKey(on_delete=django.db.models.deletion.CASCADE, to='core.space')),
            ],
            options={
                'ordering': ('-created_at', 'id'),
                'abstract': False,
            },
        ),
        migrations.CreateModel(
            name='PurchasedItem',
            fields=[
                ('id', models.UUIDField(primary_key=True, serialize=False)),
                ('purchased_at', models.DateTimeField(auto_now_add=True)),
                ('used_at', models.DateTimeField(null=True)),
                ('owner', models.ForeignKey(on_delete=django.db.models.deletion.PROTECT, to='core.member')),
                ('listing', models.ForeignKey(on_delete=django.db.models.deletion.PROTECT, to='core.shoplisting')),
            ],
        ),
        migrations.RunPython(divide_existing_balance, migrations.RunPython.noop),
    ]
