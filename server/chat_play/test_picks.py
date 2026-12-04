import json
import uuid
from types import SimpleNamespace

from django.test import SimpleTestCase, TestCase

from core.api import Problem
from core.models import Member, Message, Space
from .picks import act, start, view


class DinnerTests(SimpleTestCase):
    def setUp(self):
        self.a = SimpleNamespace(slot=1)
        self.b = SimpleNamespace(slot=2)
        self.state = start('dinner', self.a, {})

    def pick(self, seat, options):
        self.state = act('dinner', seat, self.state, 'pick', {'options': options})

    def veto(self, seat, food):
        self.state = act('dinner', seat, self.state, 'veto', {'option': food})

    def test_private_nominations_private_ballots_and_common_choice(self):
        self.pick(self.a, ['砂锅粥', '米线'])
        sealed = view('dinner', self.b, self.state)
        self.assertTrue(sealed['partner_picked'])
        self.assertNotIn('砂锅粥', str(sealed))
        with self.assertRaises(Problem):
            self.pick(self.a, ['饼', '米饭'])
        self.pick(self.a, ['砂锅粥', '米线'])
        self.pick(self.b, ['米线', '饺子'])
        self.assertEqual(view('dinner', self.a, self.state)['options'], ['砂锅粥', '米线', '饺子'])
        self.veto(self.b, '饺子')
        hidden = view('dinner', self.a, self.state)
        self.assertTrue(hidden['partner_voted'])
        self.assertIsNone(hidden['my_veto'])
        self.assertNotIn('eliminated', hidden)
        self.veto(self.a, '饺子')
        for seat in (self.a, self.b):
            self.assertEqual(view('dinner', seat, self.state)['winner'], '米线')

    def test_empty_finalist_does_not_reinstate_vetoed_food(self):
        for seat in (self.a, self.b):
            self.pick(seat, ['披萨', '炖菜'])
        self.veto(self.a, '披萨')
        self.veto(self.b, '炖菜')
        self.assertEqual(view('dinner', self.a, self.state)['winner'], '')

    def test_no_forged_ballots_and_tie_stable_on_reload(self):
        with self.assertRaises(Problem):
            self.pick(self.a, ['Ａ', 'a'])
        self.pick(self.a, ['砂锅粥', '米线'])
        with self.assertRaises(Problem):
            self.veto(self.b, '米线')
        self.pick(self.b, ['饺子', '豆腐'])
        with self.assertRaises(Problem):
            self.veto(self.a, '红豆汤')
        self.veto(self.a, '砂锅粥')
        self.veto(self.b, '饺子')
        winner = view('dinner', self.a, self.state)['winner']
        self.assertIn(winner, ['米线', '豆腐'])
        self.assertEqual(view('dinner', self.b, json.loads(json.dumps(self.state)))['winner'], winner)


class GuessTests(TestCase):
    def setUp(self):
        self.space = Space.objects.create()
        self.a, self.b = [Member.objects.create(space=self.space, name=str(i), slot=i, token_hash=str(i), recovery_hash=str(i)) for i in (1, 2)]
        self.msg = Message.objects.create(space=self.space, author=self.b, id=uuid.uuid4(), text='我小时候最怕那只蓝色的鹅')
        self.foreign = SimpleNamespace(space_id=uuid.uuid4(), slot=1)

    def game(self, **changes):
        return start('guess', self.a, {'source_id': str(self.msg.id), 'prefix': '我小时候最怕', **changes})

    def test_only_the_other_member_can_reveal_actual_source_after_submitting(self):
        game = self.game(source_text='来路不明的私聊内容', answer='伪造谜底')
        self.assertNotIn('那只蓝色的鹅', str(game))
        self.assertEqual(view('guess', self.b, game), {'phase': 'guessing', 'mine': False, 'prefix': '我小时候最怕'})
        with self.assertRaises(Problem):
            act('guess', self.a, game, 'guess', {'answer': '我猜鹅', 'slot': 2})
        game = act('guess', self.b, game, 'guess', {'answer': '打雷'})
        self.assertEqual(act('guess', self.b, game, 'guess', {'answer': '打雷'}), game)
        for seat in (self.a, self.b):
            revealed = view('guess', seat, game)
            self.assertEqual(revealed['original'], self.msg.text)
            self.assertEqual(revealed['answer'], '打雷')
        with self.assertRaises(Problem):
            act('guess', self.b, game, 'guess', {'answer': '改答案'})

    def test_withdrawn_and_foreign_source_never_return_original_or_partner_guess(self):
        game = self.game()
        done = act('guess', self.b, game, 'guess', {'answer': '打雷'})
        self.assertTrue(view('guess', self.foreign, done)['withdrawn'])
        with self.assertRaises(Problem):
            start('guess', self.foreign, {'source_id': str(self.msg.id), 'prefix': '我'})
        Message.objects.filter(pk=self.msg.pk).update(withdrawn=True)
        self.assertEqual(view('guess', self.a, done), {'phase': 'done', 'withdrawn': True})
        with self.assertRaises(Problem):
            act('guess', self.b, game, 'guess', {'answer': '打雷'})

    def test_preview_is_exact_and_both_halves_have_words(self):
        for prefix in ['', '  ', self.msg.text, self.msg.text + '！', '我不怕']:
            with self.assertRaises(Problem):
                self.game(prefix=prefix)
        game = self.game()
        Message.objects.filter(pk=self.msg.pk).update(text='我小时候最怕另一件事')
        self.assertEqual(view('guess', self.a, game), {'phase': 'done', 'withdrawn': True})
