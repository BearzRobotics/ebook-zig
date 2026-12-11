/* SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception */
/*
 * C interface to ebook-zig. UNSTABLE: names, signatures and values may change
 * in any release. Check ebz_abi_version() if that matters.
 *
 * Linking statically takes libebook_static.a and, unless built with -Dcbr=false,
 * libebook_archive.a.
 *
 * A handle may be used by one thread at a time. Strings returned for a handle
 * are NUL terminated UTF-8, belong to it and last until ebz_close().
 *
 * Handles. A publication argument must be NULL or a handle from ebz_open() that
 * has not been closed; anything else (a closed or invented pointer) is
 * undefined behaviour, which cannot be detected. NULL is safe everywhere and
 * means a book with nothing in it: ebz_close() does nothing; ebz_format(),
 * ebz_title() and the other string functions return ""; counts are 0; the
 * resource path and media type are NULL; ebz_section_document() and
 * ebz_section_overlay() return -1; and every function that returns an
 * ebz_status gives EBZ_BAD_ARGUMENT (with its outputs cleared where it has
 * them). A NULL output pointer is EBZ_BAD_ARGUMENT as well, except where a
 * parameter says it may be NULL. An index past the end gives NULL, -1 or
 * EBZ_NOT_FOUND, as each function says.
 */
#ifndef EBOOK_ZIG_H
#define EBOOK_ZIG_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define EBZ_ABI_VERSION 0

typedef struct ebz_publication ebz_publication;

typedef enum {
    EBZ_OK = 0,
    EBZ_OUT_OF_MEMORY = 1,
    EBZ_INVALID = 2,       /* damaged or breaks a rule of its format */
    EBZ_UNSUPPORTED = 3,   /* a format, version or feature not read */
    EBZ_UNSAFE = 4,        /* a path that leaves the publication */
    EBZ_LIMIT = 5,         /* a resource limit was reached */
    EBZ_NOT_FOUND = 6,
    EBZ_BAD_ARGUMENT = 7
} ebz_status;

uint32_t ebz_abi_version(void);

/*
 * Opens the publication in data[0..size]; data and out must not be NULL. The
 * bytes are copied (EBZ_LIMIT, before copying, if there are more than 2 GiB).
 * On failure *out is NULL and, if message is not NULL and message_size > 0,
 * message says why, as UTF-8 cut at a whole character.
 */
ebz_status ebz_open(const uint8_t *data, size_t size, ebz_publication **out,
                    char *message, size_t message_size);
void ebz_close(ebz_publication *publication);

/* "epub", "daisy_2_02", "daisy_3", "mobi", "azw3", "fb2", "cbz", "cbr",
 * "cb7" or "cbt". */
const char *ebz_format(const ebz_publication *publication);

/* "" when the book does not say. */
const char *ebz_title(const ebz_publication *publication);
const char *ebz_creator(const ebz_publication *publication);
const char *ebz_language(const ebz_publication *publication);
const char *ebz_identifier(const ebz_publication *publication);

size_t ebz_resource_count(const ebz_publication *publication);
const char *ebz_resource_path(const ebz_publication *publication, size_t index);
const char *ebz_resource_media_type(const ebz_publication *publication, size_t index);

/* The bytes of a resource. Release them with ebz_free(). */
ebz_status ebz_read(ebz_publication *publication, size_t index,
                    uint8_t **data, size_t *size);
void ebz_free(uint8_t *data, size_t size);

/* Reading order. Each gives a resource index, or -1 for none. */
size_t ebz_section_count(const ebz_publication *publication);
int64_t ebz_section_document(const ebz_publication *publication, size_t index);
int64_t ebz_section_overlay(const ebz_publication *publication, size_t index);

/* The table of contents, in order; depth 0 is the top level. */
typedef struct {
    uint32_t depth;
    const char *label;
    int64_t resource;      /* -1 if the entry leads nowhere */
    const char *fragment;  /* "" if none */
} ebz_toc_entry;

size_t ebz_toc_count(const ebz_publication *publication);
ebz_status ebz_toc_get(const ebz_publication *publication, size_t index,
                       ebz_toc_entry *out);

/*
 * The text of a document resource as the library lays it out in blocks (UTF-8,
 * not NUL terminated). Positions are byte offsets into it. Release it with
 * ebz_free().
 */
ebz_status ebz_text(ebz_publication *publication, size_t index,
                    uint8_t **data, size_t *size);

/*
 * A place that can be saved and found again, also after the library changes how
 * it makes text. Writes one NUL terminated line to saved. backward is 0 for a
 * reading position or the start of a highlight, 1 for the end of a highlight.
 * *needed (may be NULL) gets the bytes required, NUL included; if saved is too
 * small or NULL the result is EBZ_LIMIT.
 */
ebz_status ebz_position_save(ebz_publication *publication, size_t index,
                             uint32_t offset, int backward, char *saved,
                             size_t saved_size, size_t *needed);

typedef enum {
    EBZ_EXACT = 0,        /* the words on both sides were found */
    EBZ_PARTIAL = 1,      /* the words on one side were found */
    EBZ_APPROXIMATE = 2   /* the same fraction of the way through */
} ebz_quality;

typedef struct {
    uint32_t resource;
    int64_t section;      /* -1 if not in the reading order */
    uint32_t offset;      /* into ebz_text of resource */
    int quality;          /* an ebz_quality */
} ebz_place;

ebz_status ebz_position_resolve(ebz_publication *publication, const char *saved,
                                ebz_place *out);

/*
 * Calls report once for each finding; the strings last only for that call.
 * report may be NULL to get only the counts. See docs/standards.md for what is
 * and is not checked.
 */
typedef void (*ebz_finding_fn)(void *context, const char *id, int is_error,
                               const char *text);
ebz_status ebz_validate(const uint8_t *data, size_t size,
                        ebz_finding_fn report, void *context,
                        size_t *errors, size_t *warnings);

#ifdef __cplusplus
}
#endif
#endif
