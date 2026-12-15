"""Runs a task's hidden tests and prints one line, SCORE: <passed>/<total>. Only the standard library.

The verifier runs it from the copy of the work tree, which is where the code under test is imported from.
Each test imports that code itself, so a module that no longer imports fails every test, not one.

Tests in test_hidden_target_*.py and test_hidden_keep_*.py form two groups: "target", what the task asks for,
which fails before the change, and "keep", what worked before and must still work. When there are groups, a
line GROUP <name>: <passed>/<total> for each comes before the SCORE line, which is their sum.
"""
import os
import sys
import unittest

GROUPS = ("target", "keep")

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
sys.path.insert(0, os.getcwd())


def tests_of(suite):
    for test in suite:
        if isinstance(test, unittest.TestSuite):
            yield from tests_of(test)
        else:
            yield test


def group_of(test_id):
    """The group of a test by its module's name. A module that could not be loaded is a test of the loader's,
    named after the module."""
    module = test_id.rsplit(".", 1)[-1] if test_id.startswith("unittest.loader.") else test_id.split(".")[0]
    for group in GROUPS:
        if module.startswith("test_hidden_%s_" % group):
            return group
    return None


suite = unittest.TestLoader().discover(start_dir=here, pattern="test_hidden_*.py", top_level_dir=here)
# A suite lets go of its tests as they finish: their names are taken before it runs.
names = [test.id() for test in tests_of(suite)]
result = unittest.TextTestRunner(stream=sys.stderr, verbosity=2).run(suite)
total = result.testsRun
failed = len(result.failures) + len(result.errors) + len(result.unexpectedSuccesses)
if any(group_of(name) for name in names):
    bad = {test.id() for test, _ in result.failures + result.errors} | {test.id() for test in result.unexpectedSuccesses}
    for group in GROUPS:
        members = [name for name in names if group_of(name) == group]
        print("GROUP %s: %d/%d" % (group, sum(name not in bad for name in members), len(members)))
print("SCORE: %d/%d" % (total - failed, total))
sys.exit(0 if total > 0 and failed == 0 else 1)
