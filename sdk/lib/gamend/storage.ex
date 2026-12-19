defmodule Gamend.Storage do
  @moduledoc ~S"""
  Object storage for user uploads (avatars, and future user-generated content).

  A thin facade over a configured backend so game code never depends on where
  bytes live:

    * `Gamend.Storage.Local` — local disk, the default (great for dev and
      single-node deploys).
    * `Gamend.Storage.S3` — any S3-compatible service (AWS S3, Cloudflare
      R2, Backblaze B2, MinIO, DigitalOcean Spaces).

  Select the backend with `GAMEND_STORAGE_ADAPTER` (`local` | `s3`); see the
  settings docs for the full `GAMEND_STORAGE_*` variable list.

  ## What may be stored

  Uploaded bytes come from users, so nothing about them is trusted:

    * the *key* is server-chosen (`build_key/3`), never taken from the client -
      that is what fixes the extension, and with it the content type the object
      is served as;
    * the declared content type must be in the allow-list (`validate_upload/3`),
      and the bytes must actually be that format (`sniff_content_type/1`);
    * size is capped per object (`max_upload_bytes`) and per owner prefix
      (`max_upload_bytes_per_owner`).

  We never decode an image server-side, so there is no image-parser attack
  surface here; the risk being defended against is serving attacker-chosen bytes
  under an attacker-chosen type from our own origin.

  ## Direct uploads

  Clients never stream bytes through the app. The server issues an upload ticket
  and the client uploads straight to the backend:

      key = Storage.build_key("avatars", user.id, "me.png")
      {:ok, ticket} = Storage.presigned_upload(key, content_type: "image/png")
      # -> client PUTs the file to ticket.url, then tells the server `key` is ready

  The ticket shape is identical for local disk and S3, so the client code does
  not change between environments.

  ## What is checked, and where

  The two backends do not offer the same guarantees at upload time, so the
  checks are deliberately split:

    * **At ticket time** (both backends) the declared content type must be one
      we accept, and the key - including its extension - is server-chosen.
    * **At upload time** (local only) the size cap, the owner quota and
      `sniff_content_type/1` all run, because the bytes pass through us.
    * **At confirm time** (both backends) size and magic bytes are re-checked
      against the *stored* object, and a failing one is deleted.

  That last step is not redundant. An S3 presigned PUT goes straight to the
  bucket, so nothing in this application sees those bytes and ExAws does not
  sign the content type - confirm is the only point at which the server can
  still refuse. Anything that persists an object's URL must therefore go through
  `GamendWeb.Uploads.confirm/5` rather than trusting a key it was handed.


  **Note:** This is an SDK stub. Calling these functions will raise an error.
  The actual implementation runs on the Gamend.
  """

  @doc ~S"""
    The configured backend module (defaults to `Gamend.Storage.Local`).
  """
  @spec adapter() :: module()
  def adapter() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Storage.adapter/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Build a collision-resistant object key: `<namespace>/<owner_id>/<random><ext>`.
    
    The extension is taken (lower-cased) from `filename`; everything else is
    server-chosen so a client can't overwrite another object.
    
  """
  @spec build_key(String.t(), String.t(), String.t()) :: String.t()
  def build_key(_namespace, _owner_id, _filename) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        ""

      _ ->
        raise "Gamend.Storage.build_key/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The `Cache-Control` header for `key`, from the first matching prefix policy
    (or `default_cache_control` when none match). Used by the local serve route
    and set as S3 object metadata at upload.
    
  """
  @spec cache_control(Gamend.Storage.Adapter.key()) :: String.t()
  def cache_control(_key) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        ""

      _ ->
        raise "Gamend.Storage.cache_control/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec delete(Gamend.Storage.Adapter.key()) :: :ok | {:error, term()}
  def delete(_key) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.Storage.delete/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Deletes every object under `prefix`. Returns how many were removed.
  """
  @spec delete_prefix(String.t()) :: {:ok, non_neg_integer()} | {:error, term()}
  def delete_prefix(_prefix) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Storage.delete_prefix/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec exists?(Gamend.Storage.Adapter.key()) :: boolean()
  def exists?(_key) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        :erlang.phash2(make_ref(), 2) == 0

      _ ->
        raise "Gamend.Storage.exists?/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    File extension for a declared image content type ("" when unknown).
  """
  @spec extension_for(String.t()) :: String.t()
  def extension_for(_arg1) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        ""

      _ ->
        raise "Gamend.Storage.extension_for/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The object's bytes: `{:error, :not_found}` when there is none, any other
    error when the backend failed (a disk error, S3 down).
    
  """
  @spec get(Gamend.Storage.Adapter.key()) :: {:ok, binary()} | {:error, :not_found | term()}
  def get(_key) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Storage.get/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    One page of stored objects (admin use). Opts: `:prefix`, and `:page` and
    `:page_size` -- clamped through `Gamend.Limits` like every other listing --
    or the adapter's own `:offset` and `:limit`.
    
  """
  @spec list_objects(keyword()) :: [Gamend.Storage.Adapter.object()]
  def list_objects(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Storage.list_objects/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    An upload ticket for the client (see the module doc).
  """
  @spec presigned_upload(
          Gamend.Storage.Adapter.key(),
          keyword()
        ) :: {:ok, Gamend.Storage.Adapter.presigned()} | {:error, term()}
  def presigned_upload(_key, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Storage.presigned_upload/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The key prefixes `GET /storage/<key>` serves (`public_prefixes`), each
    ending in `/` so `pdf` cannot also admit `pdfs-private/`.
    
  """
  @spec public_prefixes() :: [String.t()]
  def public_prefixes() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        []

      _ ->
        raise "Gamend.Storage.public_prefixes/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc false
  @spec put(Gamend.Storage.Adapter.key(), iodata(), keyword()) ::
          {:ok, Gamend.Storage.Adapter.key()} | {:error, term()}
  def put(_key, _data, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Storage.put/3 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Seconds a signed read link stays valid (`signed_url_seconds`), at most S3's 7 days.
  """
  @spec signed_url_seconds() :: pos_integer()
  def signed_url_seconds() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Storage.signed_url_seconds/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    The image content type `data` actually is, read from its magic bytes
    (`nil` when it is not one of the formats we accept).
    
    A declared `Content-Type` is only a header; this is what the bytes say.
    
  """
  @spec sniff_content_type(binary()) :: String.t() | nil
  def sniff_content_type(_data) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        nil

      _ ->
        raise "Gamend.Storage.sniff_content_type/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Size and stored content type of `key`, without downloading it.
  """
  @spec stat(Gamend.Storage.Adapter.key()) ::
          {:ok, Gamend.Storage.Adapter.stat()} | {:error, term()}
  def stat(_key) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error),
          do: {:error, reason},
          else: {:ok, nil}

      _ ->
        raise "Gamend.Storage.stat/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Seconds an upload ticket stays valid (`upload_ttl_seconds`).
  """
  @spec upload_ttl_seconds() :: pos_integer()
  def upload_ttl_seconds() do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        0

      _ ->
        raise "Gamend.Storage.upload_ttl_seconds/0 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    A readable URL for `key`, safe to store: it does not expire.
    
    For an S3 bucket with no `public_url` that is `/storage/<key>`, which
    redirects to a freshly signed link. Pass `signed: true` for the signed link
    itself, which lasts `signed_url_seconds` and must not be stored.
    
  """
  @spec url(
          Gamend.Storage.Adapter.key(),
          keyword()
        ) :: String.t()
  def url(_key, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        ""

      _ ->
        raise "Gamend.Storage.url/2 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Total object count and byte size. Opts: `:prefix`.
  """
  @spec usage(keyword()) :: %{count: non_neg_integer(), bytes: non_neg_integer()}
  def usage(_opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        %{}

      _ ->
        raise "Gamend.Storage.usage/1 is a stub - only available at runtime on Gamend"
    end
  end

  @doc ~S"""
    Validate an upload's content type and size before issuing a ticket.
    
    Options: `:content_types` (allow-list, defaults to common images),
    `:max_bytes` (defaults to `GAMEND_LIMITS_MAX_UPLOAD_BYTES`).
    
  """
  @spec validate_upload(String.t(), non_neg_integer(), keyword()) ::
          :ok | {:error, :unsupported_content_type | :too_large}
  def validate_upload(_content_type, _size, _opts \\ []) do
    case Application.get_env(:gamend_sdk, :stub_mode, :raise) do
      :placeholder ->
        if reason = Application.get_env(:gamend_sdk, :stub_error), do: {:error, reason}, else: :ok

      _ ->
        raise "Gamend.Storage.validate_upload/3 is a stub - only available at runtime on Gamend"
    end
  end
end
