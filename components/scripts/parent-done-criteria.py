"""Print the parent's criteria without deciding whether they are met."""
import re
import sys

sections = []
section = None
fence = ""
for line in sys.stdin:
    line = line.rstrip()
    if fence:
        if re.fullmatch(r" {0,3}" + fence[0] + "{" + str(len(fence)) + ",}", line):
            fence = ""
    elif match := re.match(r" {0,3}(`{3,}|~{3,})", line):
        fence = match[1]
    elif re.match(r" {0,3}#{1,2}(?:\s|$)", line):
        section = None
        if line.strip() == "## Done Criteria":
            section = []
            sections.append(section)
        continue
    if section is not None and line:
        section.append(line)

if fence or len(sections) != 1 or not sections[0]:
    sys.exit("Missing, empty or ambiguous Done Criteria")

items: list[str] = []
for line in sections[0]:
    if re.match(r" {0,3}(?:[-*+]|\d+[.)])\s+(?:\[[ xX]\]\s+)?\S", line):
        items.append(line)
    elif items and line.startswith((" ", "\t")):
        items[-1] += "\n" + line
    else:
        sys.exit("Cannot identify Done Criteria items")
print("\n".join(items))
