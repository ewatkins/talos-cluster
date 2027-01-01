#!/usr/bin/env python3
"""Review every open pull request and print one list. Started by /review-prs in Discord."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import renovate_review  # noqa: E402

if __name__ == "__main__":
    sys.exit(renovate_review.report())
