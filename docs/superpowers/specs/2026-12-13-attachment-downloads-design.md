# Attachment access and downloads

Extend the handwritten `JiraEx.Attachments` module without changing generated
operations or existing upload behavior.

## API

- `list(client, issue_id_or_key, options \\ [])` returns the issue's attachment
  metadata list using the issue endpoint with `fields=attachment`.
- `get(client, attachment_id_or_metadata, options \\ [])` returns attachment
  metadata. Identifiers may be nonempty strings or integers; metadata maps must
  contain a valid string-keyed `"id"`.
- `download(client, attachment_id_or_metadata, options \\ [])` returns raw binary
  content.
- `stream(client, attachment_id_or_metadata, options \\ [])` returns
  `{:ok, enumerable}`. Network access starts on enumeration. Each item is a binary
  chunk. Failures during enumeration raise `JiraEx.Error`; stopping enumeration
  cancels the transfer and releases its resources.
- `download_to_file(client, attachment_id_or_metadata, path, options \\ [])`
  streams bytes to disk and returns `{:ok, path}` or `{:error, JiraEx.Error}`.
  Existing files are protected by default. An explicit `overwrite: true` replaces
  the destination only after a successful transfer. Partial output is removed on
  failure. Filesystem failures are represented by structured errors.

## Transport

Use Req and its default Finch transport through the existing client. Download
requests target `/rest/api/3/attachment/content/{id}`, set the query parameter
`redirect=false`, and disable automatic redirects and body decoding. Do not fetch
the metadata's arbitrary `content` URL or forward credentials to another host.
Only 200 and 206 responses represent successful downloads. Range headers remain
available through options.

Preserve raw bytes even for JSON, archives, and compressed attachment formats.
Do not retry a request after streamed bytes have been emitted; avoid duplicate
chunks. Expose request headers and transport options without allowing overrides
of the enforced download behavior. Streams are single-consumer, synchronous to
enumeration, and clean up on completion, early halt, and error.

## Errors and persistence

HTTP failures preserve status, headers and server error bodies. Transport failures
retain their causes. File failures identify the failed filesystem operation.
Invalid local inputs raise `ArgumentError`, consistent with existing helpers.
Never write an HTTP error response into the destination file. Use a uniquely
named staging file in the destination directory and publish only on success.
No implicit filename derived from server metadata is used.

## Verification

Use offline `Req.Test` cases for attachment listing and metadata, binary
preservation, file output, overwrite protection, cleanup, and HTTP failures.
Exercise Finch against a local HTTP server for multiple chunks, cancellation and
transport failures where the test adapter cannot reproduce real streaming.
Document examples and error semantics in README and ExDoc. Run the existing
precommit gate, warning-free documentation build, and Dialyzer.
