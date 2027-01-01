#!/usr/bin/env python3
"""Tests for dead_string_lint.py — the skeleton normalizer is where the subtlety lives."""

import tempfile
import unittest
from pathlib import Path

import dead_string_lint as dsl


class SkeletonTests(unittest.TestCase):
    def test_plain_key_and_literal_match_verbatim(self):
        self.assertEqual(dsl.skeletonize_key("Add marker"), "Add marker")
        self.assertEqual(dsl.skeletonize_literal("Add marker"), "Add marker")

    def test_specifiers_and_interpolations_reduce_to_the_same_hole(self):
        self.assertEqual(dsl.skeletonize_key("Charge %lld out of 100"),
                         f"Charge {dsl.HOLE} out of 100")
        self.assertEqual(dsl.skeletonize_literal("Charge \\(charge) out of 100"),
                         f"Charge {dsl.HOLE} out of 100")
        self.assertEqual(dsl.skeletonize_key("%1$@ vs %2$lld · %.2f"),
                         f"{dsl.HOLE} vs {dsl.HOLE} · {dsl.HOLE}")

    def test_percent_escape_is_not_a_hole(self):
        self.assertEqual(dsl.skeletonize_key("50%%"), "50%")
        self.assertEqual(dsl.skeletonize_literal("50%"), "50%")

    def test_escaped_backslash_paren_is_not_an_interpolation(self):
        # "\\(x" in source is a backslash then literal "(x" — no interpolation hole.
        self.assertEqual(dsl.skeletonize_literal("\\\\(x"), "\\(x")

    def test_nested_parens_inside_interpolation(self):
        self.assertEqual(dsl.skeletonize_literal("v \\(f(x)) end"), f"v {dsl.HOLE} end")

    def test_escape_sequences_decode(self):
        self.assertEqual(dsl.skeletonize_literal("a\\nb"), "a\nb")
        self.assertEqual(dsl.skeletonize_literal("0\\u{2013}100"), "0\u2013100")
        self.assertEqual(dsl.skeletonize_literal("say \\\"hi\\\""), 'say "hi"')


class EscapeRoundTripTests(unittest.TestCase):
    def test_round_trip(self):
        key = "line one\nline\ttwo \\ end"
        self.assertEqual(dsl.unescape_key(dsl.escape_key(key)), key)


class FindingsTests(unittest.TestCase):
    """A miniature repo: two dead strings, three live ones across both platforms."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        values = self.root / "android/app/src/main/res/values"
        values.mkdir(parents=True)
        (values / "strings.xml").write_text(
            '<resources>\n'
            '  <string name="used_title">T</string>\n'
            '  <string name="dead_subtitle">D</string>\n'
            '  <plurals name="used_days"><item quantity="other">d</item></plurals>\n'
            '  <string-array name="dead_tabs"><item>x</item></string-array>\n'
            '</resources>\n')
        kt = self.root / "android/app/src/main/java/com/mova/Thing.kt"
        kt.parent.mkdir(parents=True)
        kt.write_text('val t = R.string.used_title\nval d = R.plurals.used_days\n')
        (self.root / "android/app/src/main/res/layout/x.xml").parent.mkdir(parents=True, exist_ok=True)
        (self.root / "android/app/src/main/res/layout/x.xml").write_text('<Text android:text="@string/used_title"/>\n')

        cat = self.root / "Strand/Resources/Localizable.xcstrings"
        cat.parent.mkdir(parents=True)
        cat.write_text('{"sourceLanguage":"en","strings":{'
                       '"Plain used": {},'
                       '"Charge %lld of 100": {},'
                       '"\\nMultiline body\\n": {},'
                       '"Totally dead": {}}}')
        swift = self.root / "Strand/View.swift"
        swift.write_text(
            'Text("Plain used")\n'
            'Text("Charge \\(charge) of 100")\n'
            'Text("""\nMultiline body\n""")\n')

    def tearDown(self):
        self.tmp.cleanup()

    def test_dead_strings_only(self):
        dead = dsl.findings(self.root)
        self.assertIn(("android/app/src/main/res/values/*.xml", "dead_subtitle"), dead)
        self.assertIn(("android/app/src/main/res/values/*.xml", "dead_tabs"), dead)
        self.assertIn(("Strand/Resources/Localizable.xcstrings", "Totally dead"), dead)
        for live in ("used_title", "used_days"):
            self.assertNotIn(("android/app/src/main/res/values/*.xml", live), dead)
        for live in ("Plain used", "Charge %lld of 100", "\nMultiline body\n"):
            self.assertNotIn(("Strand/Resources/Localizable.xcstrings", live), dead)


if __name__ == "__main__":
    unittest.main()
