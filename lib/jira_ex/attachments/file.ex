defmodule JiraEx.Attachments.File do
  @moduledoc false

  alias JiraEx.Attachments.Download
  alias JiraEx.Error

  @spec download(JiraEx.Client.t(), JiraEx.Attachments.attachment(), String.t(), keyword()) ::
          {:ok, String.t()} | {:error, Error.t()}
  def download(client, attachment, path, options) do
    unless is_binary(path) and path != "",
      do: raise(ArgumentError, "expected a nonempty destination file path")

    {overwrite, options} = Keyword.pop(options, :overwrite, false)
    unless is_boolean(overwrite), do: raise(ArgumentError, "expected a boolean :overwrite option")
    Download.validate!(attachment, options)

    with :ok <- check_destination(path, overwrite) do
      staged_download(client, attachment, path, options, overwrite)
    end
  rescue
    error in Error -> {:error, error}
  end

  defp check_destination(_path, true), do: :ok

  defp check_destination(path, false) do
    case File.lstat(path) do
      {:ok, _} -> {:error, Error.file(:publish, path, :eexist)}
      {:error, :enoent} -> :ok
      {:error, reason} -> {:error, Error.file(:stat, path, reason)}
    end
  end

  defp staged_download(client, attachment, path, options, overwrite) do
    name = ".jira-ex-" <> Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
    staging = Path.join(Path.dirname(path), name)

    case File.open(staging, [:write, :binary, :exclusive]) do
      {:ok, file} ->
        try do
          with :ok <- transfer(client, attachment, options, file, staging) do
            publish(staging, path, overwrite)
          end
        after
          remove_staging(staging)
        end

      {:error, reason} ->
        {:error, Error.file(:open, staging, reason)}
    end
  end

  defp transfer(client, attachment, options, file, staging) do
    into = &write_chunk(&1, &2, file, staging)

    case Download.request(client, attachment, options, into) do
      {:ok, _response} -> :ok
      {:error, error} -> {:error, error}
    end
  after
    case File.close(file) do
      :ok -> :ok
      {:error, reason} -> raise Error.file(:close, staging, reason)
    end
  end

  defp write_chunk({:data, bytes}, {request, %{status: status} = response}, file, staging)
       when status in [200, 206] do
    case :file.write(file, bytes) do
      :ok -> {:cont, {request, response}}
      {:error, reason} -> raise Error.file(:write, staging, reason)
    end
  end

  defp write_chunk({:data, bytes}, {request, response}, _file, _staging),
    do: {:cont, {request, %{response | body: [response.body, bytes]}}}

  defp publish(staging, path, overwrite) do
    # A hard link atomically refuses a destination created during the transfer.
    result = if overwrite, do: File.rename(staging, path), else: File.ln(staging, path)

    case result do
      :ok -> {:ok, path}
      {:error, reason} -> {:error, Error.file(:publish, path, reason)}
    end
  end

  defp remove_staging(staging) do
    case File.rm(staging) do
      :ok -> :ok
      {:error, :enoent} -> :ok
      {:error, reason} -> raise Error.file(:remove, staging, reason)
    end
  end
end
