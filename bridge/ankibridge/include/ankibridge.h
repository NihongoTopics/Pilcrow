// C interface to Anki's Rust core. Implemented in bridge/ankibridge/src/lib.rs.
// License: GNU AGPL, version 3 or later.

#ifndef ANKIBRIDGE_H
#define ANKIBRIDGE_H

#include <stddef.h>
#include <stdint.h>

typedef struct AnkiBackend AnkiBackend;

/// Bytes owned by Rust. Free with anki_buffer_free.
typedef struct {
    uint8_t *ptr;
    size_t len;
} AnkiBuffer;

enum {
    ANKI_RUN_OK = 0,
    /// The output holds an encoded anki.backend.BackendError.
    ANKI_RUN_BACKEND_ERROR = 1,
    /// Rust panicked; the output holds a UTF-8 message.
    ANKI_RUN_PANIC = 2,
};

/// Creates a backend from an encoded anki.backend.BackendInit.
/// Returns NULL on failure, with a UTF-8 message in out_error.
AnkiBackend *anki_backend_open(const uint8_t *init, size_t init_len, AnkiBuffer *out_error);

/// Frees a backend. Close the collection first.
void anki_backend_free(AnkiBackend *backend);

/// Runs one backend method. Safe to call from any thread.
int32_t anki_backend_run(const AnkiBackend *backend, uint32_t service, uint32_t method,
                         const uint8_t *input, size_t input_len, AnkiBuffer *out);

/// Runs one JSON request of Anki's database proxy, as pylib's db_command.
/// Returns as anki_backend_run, with the JSON result in out.
int32_t anki_backend_db_command(const AnkiBackend *backend, const uint8_t *input, size_t input_len,
                                AnkiBuffer *out);

void anki_buffer_free(AnkiBuffer buffer);

/// NUL-terminated git hash of the Anki source. Free with anki_buffer_free.
AnkiBuffer anki_buildhash(void);

#endif
