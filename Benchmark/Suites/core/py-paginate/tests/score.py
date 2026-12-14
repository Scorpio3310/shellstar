"""Runs a task's hidden tests and prints one line, SCORE: <passed>/<total>. Only the standard library.

The verifier runs it from the copy of the work tree, which is where the code under test is imported from.
Each test imports that code itself, so a module that no longer imports fails every test, not one.
"""
import os
import sys
import unittest

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
sys.path.insert(0, os.getcwd())
suite = unittest.TestLoader().discover(start_dir=here, pattern="test_hidden_*.py", top_level_dir=here)
result = unittest.TextTestRunner(stream=sys.stderr, verbosity=2).run(suite)
total = result.testsRun
failed = len(result.failures) + len(result.errors) + len(result.unexpectedSuccesses)
print("SCORE: %d/%d" % (total - failed, total))
sys.exit(0 if total > 0 and failed == 0 else 1)
