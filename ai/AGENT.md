# ebook-zig — AI Agent Engineering Guidelines

These instructions apply to all AI agents and contributors working on ebook-zig.

Read this document and `ai/SPEC.md` before making changes.

The specification defines project requirements. This document defines engineering practices.

---

## 1. General Engineering Principles

- Write understandable, maintainable Zig.
- Prefer correctness over implementation speed.
- Avoid unnecessary abstractions.
- Avoid global mutable state unless technically justified.
- Keep modules independently testable.
- Prefer explicit ownership and lifetime management.
- Avoid silently ignoring errors.
- Do not claim standards compliance without evidence.
- Do not implement features merely to satisfy a superficial test.
- Preserve compatibility with existing public APIs unless an intentional breaking change is documented.

AI-generated code must remain understandable and maintainable by human developers.

## 2. Zig Requirements

- Use the Zig version established by the project build configuration.
- Follow current Zig language and standard-library conventions.
- Do not assume APIs from other Zig versions exist.
- Avoid unnecessary unsafe operations.
- Handle allocation failures explicitly.
- Use appropriate allocators and document ownership.
- Avoid hidden allocations in performance-sensitive code.
- Keep public interfaces small and predictable.
- Prefer compile-time functionality where it improves correctness or eliminates unnecessary runtime work.

Do not introduce external packages without evaluating whether they are necessary.

## 3. Architecture

Maintain the separation established in `ai/SPEC.md`.

Keep the following responsibilities independent:

- Publication management.
- Format-specific parsing.
- XML processing.
- HTML/XHTML processing.
- CSS processing.
- Rendering.
- Navigation.
- Accessibility.
- Audio.
- Validation.

Do not place format-specific parsing inside the common publication model.

Do not make the common model discard information needed by individual formats.

Do not couple the core library to DKDE, DVUI, or any GUI framework.

Rendering backends must remain replaceable.

## 4. Existing Libraries

Before implementing a capability, inspect existing BearzRobotics repositories for reusable functionality.

### xml-zig

Repository:

https://github.com/BearzRobotics/xml-zig

Evaluate xml-zig before introducing another XML dependency.

Use its existing capabilities where appropriate.

Do not duplicate XML parsing or writing functionality unnecessarily.

If xml-zig lacks a required feature:

1. Identify the missing capability.
2. Determine whether it belongs in xml-zig or ebook-zig.
3. Evaluate the effort and architectural consequences.
4. Document the decision.
5. Implement or integrate the necessary functionality.

Do not modify xml-zig's public API merely to accommodate a local shortcut.

## 5. Third-Party Dependencies

Third-party libraries are encouraged when they provide mature implementations of complex technologies.

Before introducing a dependency:

- Verify that it is actively maintained or sufficiently mature.
- Verify its license.
- Review its architecture.
- Review its build requirements.
- Review its security considerations.
- Determine whether it supports the required standards.
- Determine whether it can be vendored.
- Document why it was selected.

All dependencies must be vendored.

Do not introduce a dependency without recording its purpose and license.

Prefer existing first-party libraries over duplicating functionality.

Do not reimplement a browser engine simply to avoid using a suitable rendering dependency.

## 6. Standards Compliance

Use official specifications as the primary source of truth.

When implementing a format feature:

1. Identify the applicable specification and version.
2. Identify mandatory requirements.
3. Identify optional requirements.
4. Identify compatibility requirements.
5. Implement the feature.
6. Add appropriate tests.
7. Document limitations.

Do not rely exclusively on blog posts, tutorials, or existing implementations as normative references.

Maintain implementation coverage in the project's standards documentation.

Never label a format fully supported when significant mandatory requirements remain unimplemented.

Distinguish between:

- Parsing support.
- Validation support.
- Rendering support.
- Full specification support.
- Real-world compatibility.

These are separate capabilities.

## 7. Security

Treat all publication files as untrusted input.

Always consider:

- Integer overflow.
- Buffer overflows.
- Invalid offsets.
- Malformed XML.
- Malformed XHTML.
- Malformed archives.
- ZIP bombs.
- Excessive decompression.
- Path traversal.
- Invalid encodings.
- Resource exhaustion.
- Excessive recursion.
- Malicious SVG.
- Malicious CSS.
- Embedded JavaScript.
- External resource loading.
- Malformed audio and image resources.

Never assume a publication is trustworthy because it passes basic format detection.

Do not introduce unrestricted filesystem or network access into publication processing.

JavaScript execution, if implemented, must use a sandboxed runtime with restricted capabilities.

Do not implement DRM circumvention.

## 8. Testing

Every meaningful implementation change must include appropriate tests.

Use the existing project testing infrastructure.

Test:

- Valid input.
- Invalid input.
- Boundary conditions.
- Empty documents.
- Missing resources.
- Malformed resources.
- Unsupported features.
- Allocation failures where practical.
- Security-sensitive behavior.

Keep tests organized by format and subsystem.

Do not remove failing tests merely to obtain a successful build.

Do not weaken tests without documenting why.

A successful compilation is not proof of correctness.

A successful unit test is not proof of standards compliance.

## 9. Error Handling

Errors must be explicit and useful.

- Never silently discard malformed content.
- Distinguish fatal errors from recoverable errors.
- Preserve relevant resource and location information.
- Use stable error identifiers where appropriate.
- Avoid generic errors when a specific error can be provided.
- Do not crash on malformed publications.

When recovering from malformed documents, document the recovery behavior.

## 10. Documentation

Update documentation when implementation changes affect:

- Public APIs.
- Supported formats.
- Standards coverage.
- Dependencies.
- Build configuration.
- Security behavior.
- Known limitations.

Use official documentation and specifications as references.

Maintain architectural decisions in `docs/decisions/`.

Use `docs/manpages/template.md` when creating new manpages.

Keep `ai/AGENTS.md` focused on engineering instructions rather than duplicating the entire project specification.

## 11. Build and Dependency Management

- Use the project's Zig build system.
- Preserve offline builds.
- Vendor dependencies.
- Pin dependency versions.
- Do not introduce network downloads into normal builds.
- Keep optional features independently configurable.
- Preserve standalone library builds.
- Do not make GUI dependencies mandatory.

Optional C ABI outputs must not become mandatory for ordinary Zig consumers.

## 12. C ABI

When implementing C-compatible functionality:

- Keep the interface separate from internal Zig APIs.
- Use explicit ownership rules.
- Provide corresponding destruction functions.
- Avoid exposing Zig-specific types.
- Document error handling.
- Document ABI instability.
- Avoid leaking allocations across ownership boundaries.

Do not promise ABI stability unless the project explicitly establishes it.

## 13. Git and Repository Practices

- Do not overwrite unrelated user changes.
- Do not delete files without justification.
- Keep changes focused.
- Avoid unrelated refactoring.
- Do not fabricate test results.
- Do not claim a build succeeded unless it was actually run.
- Report incomplete work honestly.
- Do not modify project licensing without explicit authorization.

Before substantial changes, inspect the existing repository and follow its conventions.

## 14. Implementation Workflow

For substantial work:

1. Read `ai/SPEC.md`.
2. Inspect the relevant source code.
3. Inspect existing dependencies.
4. Identify the applicable standards.
5. Propose the implementation approach.
6. Implement a focused change.
7. Add tests.
8. Run relevant tests.
9. Run the project build.
10. Update documentation.
11. Report results and known limitations.

Do not attempt to implement an entire format in one unreviewable change.

Break large features into independently testable components.

## 15. Code Quality

- Keep functions focused.
- Keep modules cohesive.
- Avoid unnecessary duplication.
- Prefer descriptive names.
- Document non-obvious behavior.
- Comment why something is done, not merely what the code does.
- Avoid premature optimization.
- Avoid speculative abstractions.
- Preserve useful diagnostics.

Do not introduce TODO placeholders and describe the feature as implemented.

## 16. Final Reporting

When completing work, report:

- What changed.
- Why it changed.
- Files affected.
- Dependencies added or modified.
- Tests executed.
- Build results.
- Standards coverage affected.
- Known limitations.
- Remaining work.

Clearly distinguish completed work from planned work.

---

**Core rule:** Build a maintainable, standards-driven Zig library. AI assistance should accelerate development without sacrificing correctness, portability, security, or human understanding.

## 17. Reference Project: pdf-zig

Repository: https://github.com/BearzRobotics/pdf-zig

`pdf-zig` is a first-party reference project and should be studied before making major architectural decisions in ebook-zig.

Agents should examine its:

- Project organization.
- Zig API design.
- Third-party C library integration.
- Vendored dependency management.
- Build system.
- Optional static and shared library outputs.
- C FFI architecture.
- Error handling.
- Testing strategy.
- Documentation conventions.
- Standalone library design.

Use pdf-zig as an architectural reference, not as a requirement to copy every implementation detail.

Where appropriate, maintain consistency between both projects, particularly regarding:

- Public API conventions.
- Build configuration.
- Dependency management.
- Memory ownership.
- Error reporting.
- Optional C ABI outputs.
- Documentation and testing practices.

Do not introduce architectural differences without a technical justification.

The goal is to develop ebook-zig with the same engineering philosophy and level of completeness intended for pdf-zig, while respecting the fundamentally different requirements of ebook and accessible-publication formats.
