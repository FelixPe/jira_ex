defmodule JiraEx.MixProject do
  use Mix.Project

  def project do
    [
      app: :jira_ex,
      version: "0.0.1",
      elixir: "~> 1.16",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      name: "JiraEx",
      description: "A complete Jira Cloud REST API v3 client built on Req and Finch.",
      source_url: "https://github.com/FelixPe/jira_ex",
      package: [
        licenses: ["MIT"],
        links: %{"GitHub" => "https://github.com/FelixPe/jira_ex"},
        files: ~w(lib priv/openapi mix.exs README.md LICENSE .formatter.exs)
      ],
      docs: [main: "readme", extras: ["README.md"]],
      dialyzer: [plt_local_path: "priv/plts", plt_add_apps: [:mix]],
      aliases: aliases()
    ]
  end

  def application, do: [extra_applications: [:logger]]

  def cli, do: [preferred_envs: [precommit: :test]]

  defp deps do
    [
      {:req, "~> 0.7.5"},
      {:finch, "~> 0.25"},
      {:jason, "~> 1.4"},
      {:plug, "~> 1.16", only: :test},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:jump_credo_checks, "~> 0.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: :dev, runtime: false},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false}
    ]
  end

  defp aliases do
    [
      precommit: [
        "format --check-formatted",
        "compile --warnings-as-errors",
        "deps.unlock --check-unused",
        "credo --strict",
        "xref graph --label compile-connected --fail-above 0",
        "jira_ex.generate --check",
        "test --warnings-as-errors"
      ]
    ]
  end
end
