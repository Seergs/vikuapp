import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from check_package_literals import scan_text

KEYS = {"Task deleted", "Task moved to %@", 'Create "%@"'}


def reasons(source, **options):
    return [reason for _, reason, _ in scan_text(source, KEYS, **options)]


class CheckPackageLiteralsTests(unittest.TestCase):
    def test_reports_toast_literals_even_when_the_key_exists(self):
        source = 'toastPresenter.show("Task deleted", style: .success)'
        self.assertEqual(reasons(source), ["toast literal is never localized"])
        self.assertEqual(reasons(source, needs_bundle=False), ["toast literal is never localized"])

    def test_reports_a_toast_literal_on_the_next_line(self):
        source = 'toastPresenter.show(\n    "Task moved to \\(project.title)",\n    style: .success,\n)'
        self.assertEqual(reasons(source), ["toast literal is never localized"])

    def test_accepts_localized_toasts(self):
        source = 'toast.show(String(localized: "Task moved to \\(name(of: project))", bundle: .module), style: .success)'
        self.assertEqual(reasons(source), [])

    def test_reports_controls_without_the_module_bundle(self):
        for call in ('Toggle("Task deleted", isOn: $on)', 'DatePicker("Task deleted", selection: $date)',
                     'Text("Task deleted")', 'String(localized: "Task deleted")'):
            self.assertEqual(reasons(call), ["no bundle: .module"], call)
            self.assertEqual(reasons(call, needs_bundle=False), [], call)

    def test_reports_keys_missing_from_the_catalog(self):
        self.assertEqual(reasons('String(localized: "Nope", bundle: .module)'), ["key missing from catalog"])
        self.assertEqual(reasons('Link("Nope", destination: url)', needs_bundle=False), ["key missing from catalog"])

    def test_matches_escaped_quotes_and_interpolations_with_strings(self):
        source = 'Text("Create \\"\\(title ?? "none")\\"", bundle: .module)'
        self.assertEqual(reasons(source), [])

    def test_ignores_verbatim_text_empty_titles_and_comments(self):
        source = 'Text(verbatim: "Aa")\nTextField("", text: $text)\n/// Toggle("Done", isOn: $isDone)'
        self.assertEqual(reasons(source), [])


if __name__ == "__main__":
    unittest.main()
