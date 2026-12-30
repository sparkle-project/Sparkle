#!/usr/bin/env python3
# A script that updates the CHANGELOG when creating a release by scanning all the merged changes tagged with a specific milestone.
# Afterwards, the human is responsible for re-arranging the changelog items.
# Merged commits from pull requests should have "(#pull-request-number)" tagged at the end of the title.
# If there are multiple of these at the end of title (like from cherry picks), the first one is used.

import argparse, json, os, re, subprocess, sys

parser = argparse.ArgumentParser(description="Prepends a CHANGELOG section for the merged pull requests of a GitHub milestone.")
parser.add_argument("milestone", help="GitHub milestone name")
parser.add_argument("ref", help="Git commit or branch to look for the pull requests in")
parser.add_argument("--dry-run", action="store_true", help="Print the new section instead of writing CHANGELOG")
args = parser.parse_args()

repo_root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
changelog_path = os.path.join(repo_root, "CHANGELOG")

def run(command):
    result = subprocess.run(command, cwd=repo_root, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if result.returncode != 0:
        print("Error: `%s` failed: %s" % (" ".join(command), result.stderr.strip()), file=sys.stderr)
        sys.exit(1)
    return result.stdout

with open(changelog_path, "r") as changelog_file:
    changelog = changelog_file.read()

heading = "# %s" % args.milestone
if heading in changelog.splitlines():
    print("Error: CHANGELOG already contains a section for %s" % args.milestone, file=sys.stderr)
    sys.exit(1)

pull_requests = json.loads(run(["gh", "pr", "list", "--state", "merged", "--search", "milestone:\"%s\"" % args.milestone, "--limit", "1000", "--json", "number,title"]))
if len(pull_requests) == 0:
    print("Error: no merged pull requests found for milestone %s" % args.milestone, file=sys.stderr)
    sys.exit(1)

pull_request_pattern = re.compile(r"\(#(\d+)\)")
commits = {}
for line in run(["git", "log", "--format=%an%x00%s", args.ref]).splitlines():
    author, subject = line.split("\x00", 1)
    match = pull_request_pattern.search(subject)
    if match is None:
        continue
    number = int(match.group(1))
    if number not in commits:
        title = (subject[:match.start()] + subject[match.end():]).strip()
        commits[number] = (title, author)

milestone_numbers = set()
for pull_request in pull_requests:
    number = pull_request["number"]
    milestone_numbers.add(number)
    if number not in commits:
        print("Error: Skipped pull request #%d (%s) because no commit for it was found in %s" % (number, pull_request["title"], args.ref), file=sys.stderr)

entries = []
for number, (title, author) in commits.items():
    if number in milestone_numbers:
        entries.append("* %s (#%d) (%s)" % (title, number, author))

if len(entries) == 0:
    print("Error: no changes found, CHANGELOG was not modified", file=sys.stderr)
    sys.exit(1)

section = "%s\n\n%s\n\n" % (heading, "\n".join(entries))

if args.dry_run:
    sys.stdout.write(section)
else:
    with open(changelog_path, "w") as changelog_file:
        changelog_file.write(section + changelog)
