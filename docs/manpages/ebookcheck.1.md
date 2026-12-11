# NAME

ebookcheck - report faults in EPUB, DAISY, MOBI, AZW3, FictionBook and comic publications

# SYNOPSIS

    ebookcheck [--summary] FILE...

# DESCRIPTION

Reads each FILE and lists what is wrong with it, using ebook-zig's validator.
It checks a **subset** of the rules, mostly EPUB's. "0 errors" does not mean a
publication conforms; for a conformance verdict on EPUB use EPUBCheck.
`docs/standards.md` lists what is not checked and how the results compare.

Files are only read. Nothing is changed, and no network access is made.

# OPTIONS

--summary
: One line per file naming each kind of finding once, as
  *severity*:*rule*. Must come before the first FILE.

There are no other options, no configuration files and no environment
variables.

# OPERANDS

FILE
: A publication file. The format is taken from the content, not the name.
  Unzipped books and standard input are not accepted.

# OUTPUT

All results go to standard output. Without `--summary`, one line per finding,

    FILE: error EBZ-VAL-011: referenced resource is not in the publication (RESOURCE): DETAIL

followed by `FILE: N errors, M warnings`. At most 1000 findings are listed per
file, errors in preference to warnings; the counts on the last line are
complete, and the last line says the list was cut short. With `--summary` the
file's line ends with `(list cut short: N of M findings shown)`.

The rule identifiers (`EBZ-VAL-nnn`) are meant to stay stable. The message text
is not.

The usage message goes to standard error.

# EXIT STATUS

| Status | Meaning |
|---|---|
| 0 | No file had an error (warnings are allowed). |
| 1 | At least one file had an error or could not be read. |
| 2 | No FILE was given. |

# EXAMPLES

    ebookcheck book.epub
    ebookcheck --summary *.epub | grep error:

# SECURITY CONSIDERATIONS

Input is treated as hostile and read under the library's default limits (2 GiB
file, 512 MiB per resource, 4 GiB inflated in total). Memory use can approach
those figures for a file built to reach them. The parsers have been fuzzed;
that is evidence, not a guarantee.

# PRIVACY

Output includes file paths and names taken from inside the publication.

# COMPATIBILITY

Built with Zig 0.17.1 (`zig build`). Tried on Linux x86-64 only.

# SEE ALSO

`docs/standards.md`, `docs/decisions/0006-validation.md`, EPUBCheck.

# LICENSE

LGPL-2.1-or-later with a linking exception; see `LICENSE`.
