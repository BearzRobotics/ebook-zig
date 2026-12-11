# ebook-zig — Project Specification

**Project:** ebook-zig  
**Language:** Zig  
**Status:** Initial specification  
**Primary purpose:** Standards-compliant digital publication parsing, processing, validation, and rendering infrastructure.

---

## 1. Project Overview

ebook-zig is a standalone Zig library for working with digital publications and ebooks.

The project aims to provide comprehensive implementations of established ebook and accessible-publication formats, rather than limited readers that support only common files or basic document structures.

The library will provide:

- Publication parsing and processing.
- Standards-compliant format implementations.
- Document metadata and resource management.
- Navigation and reading-order management.
- Text extraction and document inspection.
- Accessibility information and functionality.
- Audio playback integration and synchronization.
- Publication validation and diagnostics.
- Rendering integration through suitable third-party engines.

The library must remain independent of any particular GUI toolkit or desktop environment.

DKDE may use ebook-zig as its document and ebook infrastructure, but ebook-zig must never depend on DKDE.

## 2. Project Goals

### 2.1 Primary goals

1. Implement supported publication formats as comprehensively as their specifications permit.
2. Maintain strict separation between publication formats and rendering implementations.
3. Reuse existing Zig libraries wherever appropriate.
4. Use mature third-party libraries for complex technologies when appropriate.
5. Maintain a standalone Zig API.
6. Provide optional C-compatible static and shared library outputs.
7. Support offline builds using vendored dependencies.
8. Maintain extensive conformance, compatibility, security, and regression testing.
9. Provide useful diagnostics for malformed and unsupported publications.
10. Preserve accessibility as a core project requirement.

### 2.2 Non-goals

ebook-zig is not intended to:

- Depend on DKDE or DVUI.
- Implement a complete web browser.
- Replace general-purpose HTML/CSS browser engines unnecessarily.
- Require a network connection to open publications.
- Circumvent publication DRM or access controls.
- Restrict the library to one rendering backend.
- Treat successful file parsing as proof of standards compliance.

## 3. Supported Publication Formats

All listed formats are intended implementation targets.

### 3.1 EPUB

**Priority: High**

Target specifications:

- EPUB 2.0.1
- EPUB 3.0
- EPUB 3.1
- EPUB 3.2
- EPUB 3.3

Required functionality:

- Open Container Format (OCF).
- ZIP-based publication containers.
- Package documents.
- Manifest and resource discovery.
- Spine and reading-order processing.
- Metadata extraction.
- Navigation documents and NCX compatibility.
- XHTML content documents.
- SVG content documents.
- CSS processing and integration.
- Publication resource resolution.
- Hyperlinks and cross-document references.
- Fixed-layout publications.
- Reflowable publications.
- Embedded fonts and images.
- Media overlays.
- SMIL integration.
- Accessibility metadata.
- Publication validation.
- Reading-system configuration and behavior.

EPUB 3.3 is the primary modern implementation target. Earlier versions must receive appropriate compatibility handling.

EPUB 2.0.1 must remain independently supported.

### 3.2 DAISY

**Priority: High**

Target specifications:

- DAISY 2.02
- DAISY 3

DAISY 4 must be investigated and its exact specification and compatibility requirements established before being declared a formal implementation target.

Required functionality:

- Digital talking book structures.
- Navigation control files.
- Hierarchical navigation.
- Text content documents.
- Audio content.
- SMIL synchronization.
- Audio and text synchronization.
- Page navigation.
- Section and heading navigation.
- Footnotes and annotations.
- Playback sequencing.
- Audio-only publications.
- Full-text publications.
- Full-text and audio publications.
- Partial-text and audio publications.
- Accessibility metadata and functionality.

The implementation must account for the differences between DAISY 2.02 and DAISY 3.

DAISY must not be treated as a simple XHTML extraction format.

### 3.3 MOBI

**Priority: High**

Target:

- Mobipocket ebook format.
- Legacy MOBI publication compatibility.

Required functionality:

- Container and header parsing.
- Metadata extraction.
- Text extraction.
- Record processing.
- Images and embedded resources.
- Navigation and indexing where available.
- Legacy encoding support.
- Compression support.
- Rendering integration.

The implementation should prioritize compatibility with DRM-free publications.

### 3.4 AZW3 / KF8

**Priority: High**

Target:

- Kindle Format 8 (KF8).
- AZW3 publication compatibility.

Required functionality:

- Container and record parsing.
- Metadata extraction.
- HTML/XHTML content processing.
- CSS processing.
- Images and resources.
- Navigation.
- Typography and formatting.
- Embedded fonts where supported.
- Legacy MOBI compatibility where applicable.

Proprietary or undocumented behavior must be documented separately from published format requirements.

Compatibility with DRM-protected publications is not a requirement for the initial implementation.

### 3.5 FictionBook

Added at the maintainer's request, 2026-12-08.

Target: FictionBook 2 (`.fb2`, also zipped), after its XSD schema.

Required functionality: metadata, text, sections and contents, footnotes,
pictures, legacy Cyrillic encodings.

### 3.6 Comic book archives

Added at the maintainer's request, 2026-12-08.

Target: CBZ, CBR, CB7 and CBT (page pictures in a ZIP, RAR, 7z or tar
archive), with `ComicInfo.xml` metadata. RAR is read through libarchive
(`docs/decisions/0009-libarchive-for-rar.md`); 7z and tar by this library
(`docs/decisions/0011-in-house-7z-and-tar.md`).

Required functionality: page order, page pictures, metadata, bookmarks,
reading direction.

## 4. Architecture

The project must use a modular architecture.

Publication parsing, document representation, rendering, and application interfaces must remain separate.

### 4.1 Core library

The core library owns:

- Publication lifecycle.
- Memory management.
- Document models.
- Resource management.
- Metadata.
- Navigation.
- Reading order.
- Error reporting.
- Format detection.
- Common interfaces.

### 4.2 Format implementations

Each format must have its own implementation module.

Suggested organization:

    src/
      formats/
        epub/
        daisy/
        mobi/
        azw3/

Format-specific parsing must not unnecessarily leak into other format implementations.

### 4.3 Common publication model

Implement a common publication representation.

It should provide access to:

- Publication metadata.
- Authors and contributors.
- Language.
- Identifier.
- Publisher.
- Publication date.
- Manifest resources.
- Reading order.
- Navigation hierarchy.
- Content documents.
- Media resources.
- Accessibility metadata.
- Format-specific extensions.

The common model must not discard information required by individual formats.

Format-specific metadata must remain accessible.

### 4.4 Rendering architecture

Rendering must be independent of publication parsing.

The library should expose document structures and resources to suitable rendering backends.

Required technology support:

- XML.
- XHTML.
- HTML5 where required.
- CSS.
- SVG.
- Font rendering.
- Text shaping.
- Bidirectional text.
- Audio decoding and playback integration.

The project should reuse mature third-party implementations for these technologies when appropriate.

A complete browser engine must not be reimplemented merely to display ebooks.

### 4.5 Audio architecture

Audio functionality must be independent of the GUI.

The library should expose:

- Audio resource access.
- Playback position.
- Duration.
- Playback state.
- Playback speed where supported.
- Navigation synchronization.
- Text/audio synchronization.
- Playback event reporting.

The actual audio output device and GUI controls belong to the consuming application or an optional backend.

## 5. Dependencies

### 5.1 First-party dependencies

Existing BearzRobotics libraries should be evaluated before introducing additional third-party dependencies.

**xml-zig**

Repository: https://github.com/BearzRobotics/xml-zig

Use xml-zig for XML parsing and writing where its capabilities meet the requirements of the relevant format.

Potential uses:

- EPUB package documents.
- XHTML/XML documents.
- DAISY documents.
- SMIL.
- Navigation structures.
- XML metadata.

Do not introduce a second XML parser without a documented technical justification.

### 5.2 Third-party dependencies

Candidate libraries and technologies must be evaluated for:

- Specification coverage.
- Standards compliance.
- License compatibility.
- Maintenance status.
- Security history.
- Memory safety.
- Portability.
- Build complexity.
- Vendoring feasibility.
- Integration requirements.

Potential candidates:

| Technology | Candidate |
|---|---|
| HTML parsing | Hubbub |
| DOM | LibDOM |
| CSS parsing and selection | LibCSS |
| XML | xml-zig |
| ZIP/archive handling | libarchive |
| Font rendering | FreeType |
| Text shaping | HarfBuzz |
| Bidirectional text | FriBidi |
| Audio decoding | FFmpeg |

These are candidates, not mandatory dependencies.

The project must investigate whether the NetSurf libraries can provide a coherent HTML/CSS/DOM implementation before assembling unrelated rendering components.

### 5.3 Dependency policy

- Dependencies must be vendored.
- Network access must not be required during normal builds.
- Dependency licenses must be documented.
- Dependency versions must be pinned.
- Avoid unnecessary dependencies.
- Prefer reusable libraries over duplicated implementations.
- Do not introduce dependencies solely for convenience when a suitable first-party library already exists.

Maintain dependency decisions in `docs/decisions/` and dependency documentation in `docs/dependencies.md`.

## 6. Security

Publications must be treated as untrusted input.

The implementation must defend against:

- Malformed XML.
- Malformed XHTML.
- Malformed ZIP archives.
- ZIP bombs.
- Excessive decompression.
- Path traversal.
- Resource exhaustion.
- Invalid encodings.
- Malicious SVG content.
- Malicious CSS.
- Embedded scripts.
- External resource references.
- Malicious media files.
- Integer overflow.
- Out-of-bounds access.
- Excessive recursion.
- Invalid navigation references.

Resource limits must be configurable.

The implementation must not allow a publication to access arbitrary filesystem paths or execute unrestricted system commands.

### 6.1 JavaScript

JavaScript support must be treated as an optional, isolated capability.

Where required by a supported publication specification, script execution must use a sandboxed runtime with restricted capabilities.

The runtime must not automatically receive:

- Arbitrary filesystem access.
- Unrestricted network access.
- Host process execution.
- Unrestricted native application access.

A publication without script execution support must still be readable when its other content is supported.

### 6.2 DRM

DRM must remain separate from format parsing and rendering.

The project must not implement DRM circumvention or access-control bypasses.

The architecture must not assume that all files using a given format are unencrypted or freely accessible.

## 7. Validation and Diagnostics

The library must distinguish between:

- Invalid publications.
- Malformed documents.
- Unsupported features.
- Unsupported versions.
- Missing resources.
- Recoverable errors.
- Warnings.
- Rendering limitations.

Diagnostics should include:

- Error category.
- Human-readable description.
- Relevant document or resource.
- Location information when available.
- Suggested remediation when appropriate.

Where possible, diagnostics should use stable error identifiers.

The library must not silently discard publication information.

## 8. Testing

Testing is a core development requirement.

### 8.1 Conformance testing

Use official specifications and available conformance suites.

EPUB:

- EPUBCheck.
- W3C EPUB specifications.
- Official EPUB test resources.

DAISY:

- DAISY specifications.
- Available DAISY validation tools.
- Real-world publication fixtures.

XML:

- W3C XML conformance resources.
- xml-zig's existing test coverage.

### 8.2 Test categories

Maintain separate test categories:

- Unit tests.
- Format parsing tests.
- Conformance tests.
- Compatibility tests.
- Rendering tests.
- Audio synchronization tests.
- Accessibility tests.
- Security tests.
- Malformed input tests.
- Regression tests.

### 8.3 Real-world compatibility

Test against real DRM-free publications from multiple publishers and sources.

Do not use a small collection of hand-created files as proof of format completeness.

### 8.4 Rendering tests

Rendering tests should compare output against expected results.

Where practical, include:

- Screenshot comparisons.
- Text layout comparisons.
- Navigation verification.
- Font and typography verification.
- Fixed-layout verification.
- Complex-script verification.

## 9. API Design

The public API must be Zig-first.

The API should expose:

- Publication opening.
- Format detection.
- Metadata access.
- Resource access.
- Navigation access.
- Reading-order access.
- Text extraction.
- Validation.
- Error reporting.
- Rendering backend integration.
- Audio integration.

The API must not require consumers to understand internal parser implementations.

Use explicit ownership and lifetime rules.

Avoid global mutable state unless technically justified.

### 9.1 C ABI

Optional C-compatible outputs should be supported.

The C ABI must be documented as unstable unless explicitly versioned and stabilized in the future.

The C interface must not expose Zig-specific implementation details.

Standalone Zig builds must remain available without requiring C ABI outputs.

## 10. Build System

Use Zig's build system.

Requirements:

- Standalone library builds.
- Optional static library output.
- Optional shared library output.
- Optional C ABI.
- Vendored dependencies.
- Offline build support.
- Tests.
- Examples.
- Documentation generation where appropriate.

Do not make the GUI application a build dependency.

## 11. Documentation

Maintain:

- README.md
- ai/SPEC.md
- ai/AGENTS.md
- docs/architecture.md
- docs/standards.md
- docs/dependencies.md
- docs/decisions/
- docs/manpages/

Document supported versions, implementation coverage, limitations, and known compatibility issues.

Documentation must distinguish complete implementation from partial support.

## 12. Development Milestones

### Milestone 1 — Infrastructure

- Establish project build.
- Establish public API foundations.
- Integrate xml-zig.
- Evaluate archive libraries.
- Establish diagnostics.
- Establish dependency policy.
- Establish test infrastructure.

### Milestone 2 — Document technologies

- XML processing.
- XHTML processing.
- HTML processing.
- DOM integration.
- CSS parsing.
- CSS selection.
- Layout/rendering integration.
- SVG integration.
- Font rendering.
- Text shaping.

### Milestone 3 — EPUB

- EPUB 2.0.1.
- EPUB 3.x.
- Package processing.
- Navigation.
- Reading order.
- Resource resolution.
- Validation.
- Accessibility.
- Media overlays.
- Fixed and reflowable layout.

### Milestone 4 — DAISY

- DAISY 2.02.
- DAISY 3.
- SMIL.
- Audio.
- Text synchronization.
- Accessible navigation.
- Playback integration.

### Milestone 5 — Legacy formats

- MOBI.
- AZW3/KF8.
- Legacy compatibility.
- Rendering integration.

### Milestone 6 — Completeness

- Conformance testing.
- Compatibility testing.
- Security testing.
- Performance testing.
- API stabilization.
- Documentation.

Milestones may overlap when shared infrastructure permits.

## 13. Completion Criteria

A format must not be declared fully implemented merely because it can open a sample file.

Completion requires:

1. Implementation of applicable mandatory specification requirements.
2. Appropriate handling of optional specification features.
3. Documented handling of unsupported features.
4. Conformance testing.
5. Real-world compatibility testing.
6. Malformed-input testing.
7. Security review.
8. Regression coverage.
9. Public documentation.

Maintain a standards coverage matrix documenting implementation status for individual requirements.

The project is considered mature when its supported formats have demonstrable standards compliance, broad real-world compatibility, and documented limitations.

---

**Guiding principle:** ebook-zig should become a reusable, comprehensive Zig publication library, not merely the backend of a particular ebook viewer.
