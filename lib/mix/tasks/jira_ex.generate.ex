defmodule Mix.Tasks.JiraEx.Generate do
  @shortdoc "Regenerates Jira Cloud resource modules from the pinned OpenAPI"
  @moduledoc """
  Run `mix jira_ex.generate` to regenerate resources and the operation index.
  Run `mix jira_ex.generate --check` to fail if checked-in sources have drifted.
  The default snapshot is `priv/openapi/jira-v3.json`; use `--spec PATH` to
  generate from a replacement snapshot. Generation never fetches the network.
  """
  use Mix.Task

  @impl Mix.Task
  def run(args) do
    {options, rest, invalid} = OptionParser.parse(args, strict: [check: :boolean, spec: :string])

    if rest != [] or invalid != [],
      do: Mix.raise("usage: mix jira_ex.generate [--check] [--spec PATH]")

    Mix.Task.run("compile")

    spec_path = Keyword.get(options, :spec, "priv/openapi/jira-v3.json")
    files = spec_path |> File.read!() |> Jason.decode!() |> JiraEx.Generator.files()
    expected = Enum.map(files, &elem(&1, 0))
    stale = Path.wildcard("lib/jira_ex/api/*.ex") -- expected
    if stale != [], do: Mix.raise("obsolete generated files: #{Enum.join(stale, ", ")}")

    Enum.each(files, &process_file(&1, options[:check]))

    Mix.shell().info(
      "JiraEx: #{length(files) - 1} resource modules #{if options[:check], do: "verified", else: "generated"}"
    )
  end

  defp process_file({path, content}, true) do
    unless File.exists?(path) and File.read!(path) == content do
      Mix.raise("generated source differs: #{path}; run mix jira_ex.generate")
    end
  end

  defp process_file({path, content}, _check) do
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, content)
  end
end
