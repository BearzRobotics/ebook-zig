// SPDX-License-Identifier: GPL-2.0-or-later
//! Configurable resource limits for untrusted publications (SPEC §6).
//!
//! Every default is far above what a real publication needs and far below what
//! exhausts a desktop machine. A consumer with tighter needs (an embedded
//! reader, a server) lowers them; nothing here can be disabled by the
//! publication itself.

/// Limits applied while opening and reading a publication.
pub const Limits = struct {
    /// Largest publication file accepted, in bytes.
    max_archive_bytes: u64 = 2 * gib,
    /// Most entries a ZIP central directory may list.
    max_archive_entries: u32 = 100_000,
    /// Longest entry name, in bytes.
    max_name_bytes: u32 = 4096,
    /// Largest single entry after decompression. The size a ZIP header
    /// declares is checked against this before anything is allocated.
    max_entry_bytes: u64 = 512 * mib,
    /// Total bytes inflated over the life of one `Archive`, repeats included.
    /// This bounds the work a publication can cause by listing a huge
    /// resource many times or by being read many times.
    max_inflated_bytes: u64 = 4 * gib,
    /// XML nesting depth, forwarded to xml-zig's `max_depth`.
    max_xml_depth: u32 = 256,
    /// Largest XML document accepted, forwarded to xml-zig's `max_input_bytes`.
    max_xml_bytes: u64 = 64 * mib,
    /// Largest style sheet accepted. Real ones are far smaller; every byte can
    /// become a token, so this bounds the parser's memory.
    max_css_bytes: u64 = 4 * mib,
    /// Deepest nesting of CSS blocks and functions; bounds recursion.
    max_css_depth: u32 = 128,

    /// Most metadata entries, manifest items, spine entries or guide
    /// references in one package document.
    max_package_entries: u32 = 100_000,
    /// Most references out of one content document, or entries in one table
    /// of contents.
    max_references: u32 = 200_000,

    const mib: u64 = 1024 * 1024;
    const gib: u64 = 1024 * mib;
};
