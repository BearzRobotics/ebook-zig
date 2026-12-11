/* SPDX-License-Identifier: LGPL-2.1-or-later WITH OCaml-LGPL-linking-exception */
/* Uses the C interface; the build gives it book.epub on standard input. */
#include <stdio.h>
#include <stdlib.h>
#include <ebook.h>

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "failed: %s (line %d)\n", #x, __LINE__); return 1; } } while (0)

static void count(void *context, const char *id, int is_error, const char *text)
{
    (void)id; (void)is_error; (void)text;
    ++*(size_t *)context;
}

int main(void)
{
    static const uint8_t junk[] = "not a book";
    ebz_publication *p = NULL;
    char message[200];
    size_t errors = 0, warnings = 0, calls = 0;

    CHECK(ebz_abi_version() == EBZ_ABI_VERSION);
    CHECK(ebz_open(junk, sizeof junk, &p, message, sizeof message) == EBZ_UNSUPPORTED);
    CHECK(p == NULL && message[0] != '\0');
    CHECK(ebz_open(NULL, 0, &p, NULL, 0) == EBZ_BAD_ARGUMENT);
    CHECK(ebz_validate(junk, sizeof junk, count, &calls, &errors, &warnings) == EBZ_OK);
    CHECK(errors == 1 && calls == 1);
    ebz_close(NULL);

    static uint8_t book[1 << 20];
    size_t size = fread(book, 1, sizeof book, stdin);
    CHECK(size > 0);
    CHECK(ebz_open(book, size, &p, message, sizeof message) == EBZ_OK);
    printf("%s: %zu resources, %zu sections, %zu contents entries\n",
           ebz_format(p), ebz_resource_count(p), ebz_section_count(p), ebz_toc_count(p));
    CHECK(ebz_section_count(p) > 0);
    int64_t first = ebz_section_document(p, 0);
    CHECK(first >= 0 && ebz_resource_path(p, (size_t)first) != NULL);
    CHECK(ebz_resource_path(p, ebz_resource_count(p)) == NULL);
    uint8_t *data = NULL;
    size_t length = 0;
    CHECK(ebz_read(p, (size_t)first, &data, &length) == EBZ_OK && length > 0);
    ebz_free(data, length);
    for (size_t i = 0; i < ebz_toc_count(p); i++) {
        ebz_toc_entry e;
        CHECK(ebz_toc_get(p, i, &e) == EBZ_OK && e.label != NULL);
    }
    CHECK(ebz_text(p, (size_t)first, &data, &length) == EBZ_OK && length > 0);
    ebz_free(data, length);
    char saved[1024];
    size_t needed = 0;
    CHECK(ebz_position_save(p, (size_t)first, 1, 0, NULL, 0, &needed) == EBZ_LIMIT);
    CHECK(needed > 1 && needed <= sizeof saved);
    CHECK(ebz_position_save(p, (size_t)first, 1, 0, saved, needed - 1, NULL) == EBZ_LIMIT);
    CHECK(ebz_position_save(p, (size_t)first, 1, 0, saved, needed, NULL) == EBZ_OK);
    ebz_place place;
    CHECK(ebz_position_resolve(p, saved, &place) == EBZ_OK);
    CHECK(place.resource == (uint32_t)first && place.offset == 1 && place.quality == EBZ_EXACT);
    CHECK(ebz_position_resolve(p, "nonsense", &place) == EBZ_INVALID);
    ebz_close(p);
    return 0;
}
