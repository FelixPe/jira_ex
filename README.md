# JiraEx

An Elixir client for the **Jira Cloud REST API v3**, built on **Req and Finch**.
The pinned OpenAPI snapshot generates **631 operations across 101 resource
modules**, including documented Connect/Forge routes and deprecated operations.
The separate Jira Software Agile API is not included.

This is a new library, not a drop-in replacement for Jiraffe. Responses and
request payloads use ordinary string-keyed maps, preserving custom fields.

## Installation

Add `jira_ex` to your dependencies:

```elixir
defp deps do
  [
    {:jira_ex, "~> 0.0.2"}
  ]
end
```

Requires Elixir 1.16 or later. Finch is used automatically by Req; the library
does not start a second connection pool. Applications can supply their own
supervised Finch instance.

## Authentication

```elixir
client =
  JiraEx.client("https://your-site.atlassian.net",
    auth: {:basic, "you@example.com", System.fetch_env!("JIRA_API_TOKEN")}
  )

# OAuth 2.0 / 3LO uses the Atlassian gateway and your cloud ID.
oauth =
  JiraEx.client("https://api.atlassian.com/ex/jira/YOUR_CLOUD_ID",
    auth: {:bearer, System.fetch_env!("JIRA_ACCESS_TOKEN")}
  )

# Anonymous access, where Jira permissions allow it.
anonymous = JiraEx.client("https://your-site.atlassian.net")
```

Client configuration is per instance, not global application environment.
Base URLs ending in `/rest/api/3` are also accepted. Credentials in base URLs
are rejected. Client/error inspection is redacted; explicitly inspecting error
body fields can still reveal sensitive Jira data.

## Issues and rich text

```elixir
{:ok, issue} =
  JiraEx.API.Issues.get_issue(client, "DEMO-1",
    params: [fields: ["summary", "description"], expand: "names"]
  )

{:ok, created} =
  JiraEx.API.Issues.create_issue(client,
    body: %{
      "fields" => %{
        "project" => %{"key" => "DEMO"},
        "issuetype" => %{"name" => "Task"},
        "summary" => "Created from Elixir",
        "description" => JiraEx.ADF.text("First paragraph\nSecond paragraph")
      }
    }
  )

{:ok, comment} =
  JiraEx.API.IssueComments.add_comment(client, "DEMO-1",
    body: %{"body" => JiraEx.ADF.text("A plain-text comment")}
  )
```

Jira v3 uses Atlassian Document Format for descriptions, environments, comments,
worklog comments, and multiline custom fields. `JiraEx.ADF.text/1` creates
plain-text paragraphs, not Markdown. Pass custom ADF documents unchanged.

## Finding operations

Modules follow OpenAPI tags: `JiraEx.API.Issues`, `JiraEx.API.Projects`,
`JiraEx.API.Users`, `JiraEx.API.IssueWorklogs`, and so on. Functions use
snake_case upstream operation IDs. Upstream spelling is preserved, including
`search_and_reconsile_issues_using_jql_post`.

```elixir
JiraEx.Operations.get("getIssue")
JiraEx.Operations.all()
```

Each descriptor exposes the module, function, method, path, parameter names,
request content types, and deprecation/experimental flags. Generated ExDoc
documents every operation and required input. Deprecated functions carry
`@deprecated`; prefer the newer documented operation where available.

Generated functions take a client, positional path arguments in URL order,
and keyword options:

| Option | Meaning |
| --- | --- |
| `params:` | Query map or key/value list; use documented camelCase names |
| `body:` | JSON data, multipart fields, or raw bytes |
| `headers:` | Request headers, including required operation-specific headers |
| `content_type:` | Select a documented request media type |
| `request_options:` | Req timeout, retry, and transport overrides |

Required inputs and unknown query keys are checked before sending. Arrays
follow OpenAPI form serialization, normally repeated query keys. `false`
is retained; `nil` query values are omitted. Jira validates field schemas,
permissions, and cross-parameter constraints.

## Search and pagination

Use enhanced `/search/jql`; the old `/search` endpoint is deprecated.

```elixir
{:ok, page} =
  JiraEx.API.IssueSearch.search_and_reconsile_issues_using_jql_post(client,
    body: %{"jql" => "project = DEMO", "maxResults" => 50}
  )

fetch_page = fn pagination ->
  body = Map.merge(%{"jql" => "project = DEMO"}, Map.new(pagination, fn {k, v} ->
    {Atom.to_string(k), v}
  end))

  JiraEx.API.IssueSearch.search_and_reconsile_issues_using_jql_post(client, body: body)
end

{:ok, issues} =
  JiraEx.Pagination.all(fetch_page, mode: :cursor, item_key: "issues")

# Offset-based projects endpoint:
fetch_projects = fn pagination ->
  JiraEx.API.Projects.search_projects(client, params: pagination)
end

{:ok, projects} = JiraEx.Pagination.all(fetch_projects)

# Streams yield {:ok, item}, or one terminal {:error, error}.
first_ten = fetch_projects |> JiraEx.Pagination.stream() |> Enum.take(10)
```

Pagination handles server-imposed page limits, empty pages, optional totals,
cursor loops, and explicit terminal metadata. `all/2` never returns partial
success after an error. A lazy stream may have yielded successful items before
a later error, so consumers must handle its error tuples.

## Attachments

```elixir
with {:ok, bytes} <- File.read("report.txt") do
  JiraEx.Attachments.upload(client, "DEMO-1", [{"report.txt", bytes}])
end

# For streamed/custom multipart parts, use Req's multipart field format.
JiraEx.API.IssueAttachments.add_attachment(client, "DEMO-1",
  body: [{"file", {File.stream!("report.txt"), filename: "report.txt"}}]
)
```

Multipart operations automatically include `X-Atlassian-Token: no-check`.

List an issue's attachments and access metadata or content by ID. Download helpers
also accept any attachment metadata map containing `"id"`, such as the maps in
the issue's `fields.attachment` array:

```elixir
{:ok, attachments} = JiraEx.Attachments.list(client, "DEMO-1")
{:ok, metadata} = JiraEx.Attachments.get(client, "10001")

{:ok, bytes} = JiraEx.Attachments.download(client, metadata)
{:ok, "report.pdf"} = JiraEx.Attachments.download_to_file(client, metadata, "report.pdf")

# Replace an existing file only after the download succeeds.
JiraEx.Attachments.download_to_file(client, "10001", "report.pdf", overwrite: true)

# Range requests return only the requested bytes.
JiraEx.Attachments.download(client, "10001", headers: [{"range", "bytes=0-1023"}])

# The request starts when the Enumerable is consumed.
{:ok, chunks} =
  JiraEx.Attachments.stream(client, metadata, request_options: [receive_timeout: 60_000])

Enum.each(chunks, fn bytes -> IO.binwrite(:stdio, bytes) end)
```

Downloads request Jira's attachment content endpoint with `redirect=false`, without
following metadata URLs or forwarding credentials to another host. JSON, archives,
and binary files remain raw bytes. Unexpected redirects return errors rather than
being followed. Automatic retries are disabled to prevent replaying streamed bytes.

`download_to_file/4` writes chunks directly to a staging file in the destination
directory and publishes it only after a successful transfer. The parent directory
must exist. Existing files are protected by default, including files created during
the download. Failed transfers remove staging output and leave existing content
unchanged. HTTP, transport, and filesystem failures return `{:error, %JiraEx.Error{}}`;
file error causes identify `:operation`, `:path`, and `:reason`.

`stream/3` returns `{:ok, enumerable}` without making a request. Each enumeration
makes a fresh request in that process. Failures during enumeration raise
`JiraEx.Error`; stopping early cancels the transfer. This uses Req's mailbox
streaming, so chunks can arrive faster than they are consumed. For bounded-memory
file downloads, prefer `download_to_file/4`.

## Generic requests and errors

```elixir
JiraEx.request(client, :get, "/myself")
JiraEx.request(client, :get, "/rest/api/3/myself")

# Includes status and headers, useful for downloads and asynchronous 303 tasks.
JiraEx.Client.request(client, :get, "/myself")

case JiraEx.API.Issues.get_issue(client, "DEMO-1") do
  {:ok, issue} ->
    issue

  {:error, %JiraEx.Error{reason: :http, status: status, messages: messages}} ->
    {:jira_error, status, messages}

  {:error, %JiraEx.Error{reason: :transport, cause: cause}} ->
    {:transport_error, cause}
end
```

HTTP errors retain Jira messages, field errors, body, status, and headers.
Transport failures retain their cause. Successful empty bodies remain empty.
303 task responses are returned, not followed. Other non-2xx statuses are errors.
Absolute URLs and URL/method overrides are rejected by the generic request API.

## HTTP configuration

```elixir
client =
  JiraEx.client("https://your-site.atlassian.net",
    auth: {:bearer, System.fetch_env!("JIRA_ACCESS_TOKEN")},
    finch: [name: MyApp.Finch],
    receive_timeout: 60_000,
    max_retries: 2
  )
```

Defaults: 30-second receive timeout, redirects disabled, up to three retries
for transient **GET/HEAD** failures, with Retry-After honored. Writes are not
replayed. Set `retry: false` to disable retries, or explicitly opt into
`retry: :transient` only when replaying writes is acceptable. Retry logs are
disabled by default. Other Req transport options are available.
When using Req's automatically managed pools, `connect_options: [timeout: 10_000]`
configures the connection timeout. Do not combine `:connect_options` with a
caller-owned `:finch` pool; configure that pool in your application's supervisor.

## Offline tests and quality

```elixir
Req.Test.stub(:jira, fn conn ->
  Req.Test.json(conn, %{"key" => "DEMO-1"})
end)

client = JiraEx.client("https://example.net", plug: {Req.Test, :jira})
{:ok, %{"key" => "DEMO-1"}} = JiraEx.API.Issues.get_issue(client, "DEMO-1")
```

`Req.Test` callers should include `{:plug, "~> 1.16", only: :test}` in their
own project. Tests exercise every generated wrapper's request routing and
serialization, with focused cases for errors, authentication, pagination,
retry safety, binary responses, and attachments. They require no Jira credentials.
Offline contracts do not replace testing permissions and payloads against your
own Jira instance.

```sh
mix deps.get
mix precommit
mix docs --warnings-as-errors
mix dialyzer
mix deps.audit
mix hex.audit
mix test --cover
```

Inspired by [Guarding Against AI Drift](https://mikezornek.com/posts/2026/7/guarding-against-ai-drift/),
`mix precommit` checks formatting, warning-free compilation/tests, unused lock
entries, strict Credo (including Jump's test-quality checks), compile-connected
coupling, and generated-source drift. CI additionally builds warning-free docs,
runs cached Dialyzer and dependency audits, and lints workflows. Coverage is
available locally, not a percentage-based CI gate. Phoenix-only tools and
context-boundary enforcement are unnecessary for this focused HTTP library.

## Regeneration

The official specification is pinned at `priv/openapi/jira-v3.json`, not fetched
during compilation. See `priv/openapi/NOTICE` for source, version, and checksum.

```sh
mix jira_ex.generate
mix jira_ex.generate --check
mix jira_ex.generate --spec /path/to/replacement.json
```

Review upstream changes before replacing the snapshot. Regeneration is
deterministic; name collisions and unsupported references fail explicitly.
If an upstream tag is removed, remove its obsolete generated module deliberately
before regenerating. Generated modules must not be edited manually.

## License

JiraEx is MIT licensed; the original Jiraffe MIT notice is retained.
The bundled Atlassian OpenAPI specification is Apache-2.0 licensed, with its
license and provenance in `priv/openapi`.
