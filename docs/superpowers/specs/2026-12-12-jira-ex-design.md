# JiraEx design

## Goal and scope

Create a new Elixir library named `JiraEx`, packaged as `:jira_ex`, on the
`cloud_api_v3` branch. Cover every operation in a pinned Atlassian Jira Cloud
REST API v3 OpenAPI snapshot, including clearly labeled deprecated and
experimental operations. The older `develop` branch is inspiration, not a
compatibility constraint. The separate Jira Software Agile API is out of scope.

## Architecture

Generate documented resource modules and functions from OpenAPI tags and
operation IDs. Use deterministic naming, explicit path parameters, and
keyword options for query parameters, request bodies, and request overrides.
Keep JSON payloads and responses as string-keyed maps to preserve custom fields
and avoid brittle response structs. Include an operation index and a generic
request API. Never create atoms from remote response data.

Check in the upstream OpenAPI snapshot and provide a deterministic Mix
regeneration task. Generation must handle every operation rather than silently
skipping unfamiliar parameter or body types. Generated documentation records
the operation ID, method, path, parameter requirements, and deprecation status.

## HTTP client

Use immutable per-instance clients built on Req, with Finch as the default
transport. Support a caller-owned Finch pool and request options for
timeouts/testing. Support basic email/API-token authentication, bearer tokens,
and anonymous requests. Accept explicit site URLs and OAuth gateway base URLs.
Keep secrets out of inspection output and error messages.

Resource functions return `{:ok, body}` or `{:error, %JiraEx.Error{}}`.
The generic request layer offers access to response status and headers.
Represent HTTP, transport, and pagination failures explicitly. Preserve Jira
error messages, field errors, response body, status, and response headers.
Handle empty successful responses and binary downloads.

Retry only safe reads by default, with bounded retries and Retry-After support.
Do not replay writes unless explicitly opted in. Disable redirects by default
so requests cannot forward credentials unexpectedly; preserve asynchronous
303 responses for the caller.
Encode path segments and validate options without restricting arbitrary
custom-field payloads.

## Pagination and rich text

Provide a shared explicit pagination helper supporting both `startAt` offsets
and `nextPageToken` cursors. Support caller-specified item keys, eager collection,
and lazy enumeration. Preserve errors rather than reporting partial success.
Detect repeated cursors/non-progress and terminate correctly on empty pages,
explicit terminal metadata, and server-imposed page sizes.

Pass ADF documents through unchanged. Provide a small plain-text-to-ADF helper
for issue descriptions, comments, worklogs, and rich-text custom fields.
Multipart attachment uploads include `X-Atlassian-Token: no-check`.

## Documentation and validation

Provide README examples and ExDoc configuration for authentication, core
operations, generated naming, arbitrary endpoints, pagination, ADF,
attachments, transport overrides, retries, errors, and regeneration.
Preserve the repository's MIT license.

Use offline ExUnit tests and Req.Test to exercise authentication, path/query
encoding, JSON bodies, binary/empty responses, structured errors, retry safety,
pagination including errors and loop detection, multipart uploads, and
representative generated endpoints. Verify complete one-to-one operation/path
coverage against the snapshot and reproducible generation. CI runs formatting,
compilation with warnings treated as errors, and tests.

## Approval

The user selected full generated API coverage, approved map-based resource
functions and this architecture, and authorized writing and committing the
specification without another review checkpoint.
