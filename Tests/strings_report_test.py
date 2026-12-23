"""Tests for scripts/strings_report.py. Run with: python3 Tests/strings_report_test.py"""
import contextlib
import io
import json
import pathlib
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent / "scripts"))
from strings_report import problems, report, states

KEY = "%@ and %lld more aren't trusted."


def unit(value, state="translated"):
    return {"stringUnit": {"state": state, "value": value}}


def plural(**forms):
    return {"variations": {"plural": {name: unit(value) for name, value in forms.items()}}}


def substituted(text="%1$@ + %#@more@", spec="lld", **forms):
    return {**unit(text), "substitutions": {"more": {"argNum": 2, "formatSpecifier": spec, **plural(**forms)}}}


class Problems(unittest.TestCase):
    def ok(self, key, localization):
        self.assertEqual(list(problems(key, localization)), [])

    def broken(self, key, localization, expected):
        self.assertTrue(any(expected in p for p in problems(key, localization)), list(problems(key, localization)))

    def test_plain_text(self):
        self.ok("Off", unit("Выкл."))
        self.ok("%@ of %lld", unit("%2$lld: %1$@"))
        self.broken("Off", unit(" "), "is empty")
        self.ok(KEY, unit("%2$lld + %@"))
        self.broken(KEY, unit("%1$@ + %lld"), "placeholders")
        self.broken("Step %lld", unit("Шаг"), "placeholders")
        self.broken("Used %@", unit("Был %lld"), "placeholders")
        self.broken("Off", unit("Aus %s"), "placeholders")
        self.broken("Off", unit("Aus %"), "placeholders")
        self.ok("Off", unit("100 %%"))
        self.broken(KEY, unit("%1$@ %2$@ %2$lld"), "placeholders")
        self.broken(KEY, unit("%1$@ %2$lld %2$@"), "placeholders")
        self.broken("Click **OK**", unit("Нажмите OK"), "bold")

    def test_plural_forms(self):
        self.ok(KEY, plural(one="%1$@ и ещё %2$lld", other="%1$@ и ещё %2$lld"))
        self.broken(KEY, plural(one="%1$@ и ещё одно", other="%1$@ и ещё %2$lld"), "placeholders")
        self.broken(KEY, plural(one="ещё %2$lld", other="%1$@ и ещё %2$lld"), "placeholders")
        self.broken(KEY, plural(one="%1$@ и ещё %2$lld"), "without “other”")

    def test_plural_forms_need_one_number(self):
        for key in ("Back", "Last used %@", "macOS %lld.%lld"):
            self.broken(key, plural(one=key, other=key), "exactly one number")

    def test_substitutions(self):
        self.ok(KEY, substituted(one="%arg приложение", few="%arg приложения", other="%arg приложений"))
        self.ok(KEY, substituted(text="%#@more@ + %@", other="%arg"))
        self.broken(KEY, substituted(one="одно приложение", other="%arg приложений"), "needs %arg")
        self.broken(KEY, substituted(few="", other="%arg"), "empty form")
        self.broken(KEY, substituted(other="%arg of %@"), "no other placeholder")
        self.broken(KEY, substituted(other="%arg %s"), "no other placeholder")
        self.broken(KEY, substituted(few="%arg"), "without “other”")
        self.broken(KEY, substituted(spec="@", other="%arg"), "placeholders")
        self.broken(KEY, substituted(text="ещё %#@more@", other="%arg"), "placeholders")
        self.broken(KEY, unit("%1$@ + %#@more@"), "placeholders")

    def test_states_include_substitutions(self):
        localization = substituted(other="%arg")
        localization["substitutions"]["more"]["variations"]["plural"]["few"] = unit("%arg", "needs_review")
        self.assertIn("needs_review", states(localization))

    def run_report(self, strings):
        with tempfile.NamedTemporaryFile("w", suffix=".xcstrings") as file:
            json.dump({"sourceLanguage": "en", "strings": strings}, file)
            file.flush()
            with contextlib.redirect_stdout(io.StringIO()) as output:
                return report(file.name), output.getvalue()

    def test_broken_new_text_fails_the_report(self):
        localization = substituted(few="", other="%arg")
        localization["substitutions"]["more"]["variations"]["plural"]["few"] = unit("", "new")
        code, output = self.run_report({KEY: {"localizations": {"ru": localization}}})
        self.assertEqual(code, 1)
        self.assertIn("1 unfinished", output)

    def test_broken_english_fails_the_report(self):
        self.assertEqual(self.run_report({KEY: {"localizations": {"en": unit("%1$@ and more")}}})[0], 1)

    def test_counts(self):
        code, output = self.run_report({
            "A": {"localizations": {"ru": unit("А")}}, "B": {"localizations": {"ru": unit("Б", "needs_review")}},
            "C": {"localizations": {"ru": unit("В", "new")}}, "D": {}, "E": {"shouldTranslate": False}})
        self.assertEqual(code, 0)
        self.assertIn("ru: 1 of 4 confirmed, 1 to review, 1 unfinished, 1 missing", output)


if __name__ == "__main__":
    unittest.main()
