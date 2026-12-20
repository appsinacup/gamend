defmodule GamendWeb.Plugs.Idempotency do
  @moduledoc """
  Lets a client send a signed-in API write again without it running twice
  (`Gamend.Idempotency`).

  A `POST`, `PUT`, `PATCH` or `DELETE` that carries an `Idempotency-Key`
  header runs once for that key. The same key on the same path, with the same
  body, answers the first call's status and body again, with
  `Idempotency-Replayed: true`, and the controller does not run. A call with
  no header is untouched.

  It runs in the `:api_auth` pipelines, after the caller is known, so it
  covers every signed-in route, a host's own included. Routes with no
  signed-in caller (sign-in, refresh, webhooks) ignore the header.

  | The key is | Answer |
  |---|---|
  | finished | the first reply, replayed |
  | still running | 409 `idempotency_in_progress` |
  | sent before with another body or query | 422 `idempotency_key_reused` |
  | ended in a 5xx, or its server stopped | 409 `idempotency_outcome_unknown` |
  | not 1 to 255 printable characters, or sent twice | 422 `idempotency_key_invalid` |

  Every reply below 500 is the call's answer and is kept, a refusal included:
  a 422 sent again with its key is the same 422. A 429 is the exception: it
  ran nothing and says to come back later, so it frees the key.

  A route opts out with `private: %{gamend_idempotency: reason}`. `:own` keeps
  the key its own way: `POST /hooks/call` does, so a hook call's key is the
  same one over HTTP, the socket and WebRTC. `:secret` ignores it, because its
  reply holds tokens, which are never stored.

  The request is told apart by its query string and its raw body. A multipart
  body is not read whole, so it is not part of the comparison.
  """

  @behaviour Plug

  import Plug.Conn

  alias Gamend.Accounts.Scope
  alias Gamend.Idempotency
  alias GamendWeb.Reply

  require Gamend.HttpHeader, as: HttpHeader

  @methods ~w(POST PUT PATCH DELETE)

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{method: method, private: private} = conn, _opts)
      when method in @methods and not is_map_key(private, :gamend_idempotency) do
    case key(conn) do
      :none -> conn
      {:ok, key} -> claim(conn, key)
      :invalid -> refuse(conn, :idempotency_key_invalid)
    end
  end

  def call(conn, _opts), do: conn

  @doc """
  The request's `Idempotency-Key`: `{:ok, key}`, `:none` when it sent no such
  header, `:invalid` when it sent more than one. For a route that keeps the
  key its own way.
  """
  @spec key(Plug.Conn.t()) :: {:ok, String.t()} | :none | :invalid
  def key(conn) do
    case get_req_header(conn, HttpHeader.idempotency_key()) do
      [] -> :none
      [key] -> {:ok, key}
      _ -> :invalid
    end
  end

  defp claim(conn, key) do
    with user_id when is_binary(user_id) <- Scope.user_id(conn.assigns[:current_scope]),
         {:ok, claim} <- Idempotency.claim(user_id, scope(conn), key, request(conn)) do
      register_before_send(conn, &settle(&1, claim))
    else
      {:replay, {status, content_type, body}} -> replay(conn, status, content_type, body)
      {:error, reason} -> refuse(conn, reason)
      # No signed-in caller: the pipeline has already answered, or will.
      nil -> conn
    end
  end

  defp scope(conn), do: conn.method <> " " <> conn.request_path

  defp request(conn), do: {conn.query_string, conn.private[:raw_body]}

  # Runs as the reply leaves. A 429 refused before anything ran, and kept it
  # would refuse every retry until the key is forgotten.
  defp settle(%Plug.Conn{status: 429} = conn, claim) do
    Idempotency.release(claim)
    conn
  end

  # A 5xx is no answer to give back, and neither is
  # a reply sent in chunks or from a file, which has no body here.
  defp settle(%Plug.Conn{status: status, resp_body: body} = conn, claim)
       when is_integer(status) and status < 500 and not is_nil(body) do
    content_type = conn |> get_resp_header(HttpHeader.content_type()) |> List.first()
    Idempotency.finish(claim, {status, content_type, IO.iodata_to_binary(body)})
    conn
  end

  defp settle(conn, claim) do
    Idempotency.lose(claim)
    conn
  end

  defp replay(conn, status, content_type, body) do
    conn = put_resp_header(conn, HttpHeader.idempotency_replayed(), "true")

    conn =
      if content_type,
        do: put_resp_header(conn, HttpHeader.content_type(), content_type),
        else: conn

    conn |> send_resp(status, body) |> halt()
  end

  defp refuse(conn, reason), do: conn |> Reply.reply_reason(reason) |> halt()
end
