defmodule Gamend.Payments.Providers.Google do
  @moduledoc """
  Google Play Billing adapter.

  Validates one-time purchases and subscriptions through Android Publisher API.
  Real-time developer notifications are decoded here and processed by
  `Gamend.Payments`.
  """

  @androidpublisher_scope "https://www.googleapis.com/auth/androidpublisher"
  @token_url "https://oauth2.googleapis.com/token"

  @behaviour Gamend.Payments.Provider

  alias Gamend.Payments.Params
  alias Gamend.Payments.ProviderConfig
  require Logger
  require Gamend.Payments.PaymentEnvironment, as: PaymentEnvironment
  require Gamend.Payments.ProviderId, as: ProviderId
  require Gamend.Payments.PurchaseStatus, as: PurchaseStatus

  @yes "yes"
  @subscription "subscription"
  @data "data"

  @publisher_base_url "https://androidpublisher.googleapis.com/androidpublisher/v3"

  @active_subscription_states ~w(
    SUBSCRIPTION_STATE_ACTIVE
    SUBSCRIPTION_STATE_IN_GRACE_PERIOD
  )

  def config_status do
    package_name = config_value("GOOGLE_PLAY_PACKAGE_NAME", :google_play_package_name)
    service_json = service_account_json()
    access_token = config_value("GOOGLE_PLAY_ACCESS_TOKEN", :google_play_access_token)
    rtdn_token = config_value("GOOGLE_PLAY_RTDN_TOKEN", :google_play_rtdn_token)
    auth_configured = present?(access_token) or match?({:ok, _}, service_json)

    %{
      provider: ProviderId.google(),
      configured: present?(package_name) and auth_configured,
      package_name_configured: present?(package_name),
      service_account_configured: auth_configured,
      rtdn_token_configured: present?(rtdn_token),
      auto_acknowledge: auto_acknowledge?()
    }
  end

  def validate_purchase(_user, attrs) when is_map(attrs) do
    attrs = Params.normalize(attrs)

    with {:ok, token} <- purchase_token(attrs),
         {:ok, package_name} <- package_name(),
         {:ok, access_token} <- access_token(attrs) do
      if subscription_purchase?(attrs) do
        validate_subscription(package_name, token, access_token)
      else
        with {:ok, product_id} <- product_id(attrs) do
          validate_one_time_product(package_name, product_id, token, access_token)
        end
      end
    end
  end

  @doc """
  Acknowledges a purchase the server granted, a one-time product or a
  subscription: Play refunds one nobody acknowledged within three days, and a
  client that crashed between the grant and its own acknowledgement would
  lose it. Only after the grant (`Payments.validate_store_purchase/3` calls
  this once the purchase is completed), so a purchase the server refused
  stays unacknowledged and Play refunds it. A failure refuses nothing: the
  purchase is granted, the client acknowledges as well, and a revalidation
  (or, for a subscription, Play's next notification about it) tries again.
  Logged.
  """
  def acknowledge(
        %{
          "status" => PurchaseStatus.completed(),
          "original_transaction_id" => token,
          "raw_payload" => %{
            "google_subscription_purchase" =>
              %{"acknowledgementState" => "ACKNOWLEDGEMENT_STATE_PENDING"} = body
          }
        } = validation
      )
      when is_binary(token) do
    with {:ok, line_item} <- first_line_item(body),
         product_id when is_binary(product_id) <-
           line_item["productId"] || validation["product_id"] do
      send_acknowledgement(:subscriptions, product_id, token)
    else
      reason -> log_unacknowledged(reason)
    end
  end

  # Play's v1 products API: `acknowledgementState` 0 is not yet acknowledged.
  def acknowledge(%{
        "status" => PurchaseStatus.completed(),
        "original_transaction_id" => token,
        "product_id" => product_id,
        "raw_payload" => %{"google_product_purchase" => %{"acknowledgementState" => 0}}
      })
      when is_binary(token) and is_binary(product_id) do
    send_acknowledgement(:products, product_id, token)
  end

  def acknowledge(_validation), do: :ok

  defp send_acknowledgement(kind, product_id, token) do
    with true <- auto_acknowledge?(),
         {:ok, package_name} <- package_name(),
         {:ok, access_token} <- access_token(%{}),
         {:ok, _body} <-
           post_json(acknowledge_url(kind, package_name, product_id, token), access_token, %{}) do
      :ok
    else
      false -> :ok
      reason -> log_unacknowledged(reason)
    end
  end

  defp log_unacknowledged(reason) do
    Logger.warning("google play: purchase not acknowledged: #{inspect(reason)}")
    :ok
  end

  defp acknowledge_url(kind, package_name, product_id, token) do
    encoded_package = URI.encode(package_name, &URI.char_unreserved?/1)
    encoded_product = URI.encode(product_id, &URI.char_unreserved?/1)
    encoded_token = URI.encode(token, &URI.char_unreserved?/1)

    "#{publisher_base_url()}/applications/#{encoded_package}/purchases/#{kind}/#{encoded_product}/tokens/#{encoded_token}:acknowledge"
  end

  def verify_webhook(raw_body, authorization_header) when is_binary(raw_body) do
    with :ok <- verify_rtdn_token(authorization_header),
         {:ok, envelope} <- Jason.decode(raw_body),
         {:ok, message} <- required_map(envelope, "message"),
         {:ok, data} <- Params.required_binary(message, @data),
         {:ok, decoded} <- Base.decode64(data),
         {:ok, notification} <- Jason.decode(decoded) do
      {:ok,
       notification
       |> Params.normalize()
       |> Map.put("message_id", message["messageId"] || message["message_id"])
       |> Map.put("subscription", envelope["subscription"])}
    end
  end

  defp validate_one_time_product(package_name, product_id, token, access_token) do
    encoded_package = URI.encode(package_name, &URI.char_unreserved?/1)
    encoded_product = URI.encode(product_id, &URI.char_unreserved?/1)
    encoded_token = URI.encode(token, &URI.char_unreserved?/1)

    url =
      "#{publisher_base_url()}/applications/#{encoded_package}/purchases/products/#{encoded_product}/tokens/#{encoded_token}"

    # Not acknowledged here: the server has not decided yet, and one it
    # refuses must stay unacknowledged for Play to refund it (`acknowledge/1`).
    with {:ok, body} <- get_json(url, access_token) do
      {:ok,
       %{
         "product_id" => body["productId"] || product_id,
         "transaction_id" => body["orderId"] || token,
         "original_transaction_id" => body["purchaseToken"] || token,
         "status" => google_product_status(body["purchaseState"]),
         "quantity" => body["quantity"] || 1,
         "environment" => google_product_environment(body),
         "raw_payload" => %{"google_product_purchase" => body}
       }}
    end
  end

  defp validate_subscription(package_name, token, access_token) do
    encoded_package = URI.encode(package_name, &URI.char_unreserved?/1)
    encoded_token = URI.encode(token, &URI.char_unreserved?/1)

    url =
      "#{publisher_base_url()}/applications/#{encoded_package}/purchases/subscriptionsv2/tokens/#{encoded_token}"

    with {:ok, body} <- get_json(url, access_token),
         {:ok, line_item} <- first_line_item(body) do
      status = google_subscription_status(body["subscriptionState"], line_item)

      {:ok,
       %{
         "product_id" => line_item["productId"],
         "transaction_id" =>
           line_item["latestSuccessfulOrderId"] || body["latestOrderId"] || token,
         # The token itself: it is the subscription's for its whole life
         # (every renewal keeps it), and the one Play's notifications name.
         # A plan change or a resubscribe mints a new token, linked to the old
         # one; that link is kept apart, so the new token's notifications find
         # its own purchase.
         "original_transaction_id" => token,
         "linked_purchase_token" => body["linkedPurchaseToken"],
         "status" => status,
         "quantity" => 1,
         "currency" => recurring_currency(line_item),
         "amount" => recurring_amount(line_item),
         "environment" => google_subscription_environment(body),
         "expires_at" => line_item["expiryTime"],
         "raw_payload" => %{"google_subscription_purchase" => body}
       }}
    end
  end

  defp google_product_status(0), do: PurchaseStatus.completed()
  defp google_product_status(1), do: PurchaseStatus.cancelled()
  defp google_product_status(2), do: PurchaseStatus.pending()
  defp google_product_status(_state), do: PurchaseStatus.pending()

  defp google_subscription_status(state, _line_item) when state in @active_subscription_states,
    do: PurchaseStatus.completed()

  # Play's "canceled" is auto-renew turned off: the period is paid and the
  # player keeps it to `expiryTime`, which ends the entitlement. Only once
  # that has passed is it over.
  defp google_subscription_status("SUBSCRIPTION_STATE_CANCELED", line_item),
    do:
      if(paid_ahead?(line_item), do: PurchaseStatus.completed(), else: PurchaseStatus.cancelled())

  defp google_subscription_status("SUBSCRIPTION_STATE_EXPIRED", _line_item),
    do: PurchaseStatus.revoked()

  defp google_subscription_status("SUBSCRIPTION_STATE_ON_HOLD", _line_item),
    do: PurchaseStatus.pending()

  defp google_subscription_status(_state, _line_item), do: PurchaseStatus.pending()

  defp paid_ahead?(%{"expiryTime" => expiry}) when is_binary(expiry) do
    case DateTime.from_iso8601(expiry) do
      {:ok, at, _offset} -> DateTime.compare(at, DateTime.utc_now()) == :gt
      _ -> false
    end
  end

  defp paid_ahead?(_line_item), do: false

  defp google_product_environment(%{"purchaseType" => 0}), do: PaymentEnvironment.test()
  defp google_product_environment(_body), do: ProviderConfig.environment()

  defp google_subscription_environment(%{"testPurchase" => nil}), do: ProviderConfig.environment()
  defp google_subscription_environment(%{"testPurchase" => _value}), do: PaymentEnvironment.test()

  defp google_subscription_environment(_body), do: ProviderConfig.environment()

  defp first_line_item(%{"lineItems" => [line_item | _]}) when is_map(line_item),
    do: {:ok, line_item}

  defp first_line_item(_body), do: {:error, :missing_google_subscription_line_item}

  defp recurring_currency(%{
         "autoRenewingPlan" => %{"recurringPrice" => %{"currencyCode" => currency}}
       }),
       do: currency

  defp recurring_currency(_line_item), do: nil

  # In the currency's minor unit, as every amount is kept: JPY has none, so
  # `units: 500` is 500, not 50000; KWD has three.
  defp recurring_amount(%{"autoRenewingPlan" => %{"recurringPrice" => price}})
       when is_map(price) do
    Params.units_nanos_to_minor(
      parse_int(price["units"], 0),
      parse_int(price["nanos"], 0),
      price["currencyCode"]
    )
  end

  defp recurring_amount(_line_item), do: nil

  defp subscription_purchase?(attrs) do
    attrs["purchase_type"] in [@subscription, "subs"] or
      attrs["type"] in [@subscription, "subs"] or
      attrs["subscription"] == true or
      (is_nil(attrs["product_id"]) and is_nil(attrs["productId"]) and is_nil(attrs["sku"]))
  end

  defp purchase_token(attrs) do
    case attrs["purchase_token"] || attrs["purchaseToken"] || attrs["token"] do
      value when is_binary(value) and value != "" -> {:ok, value}
      _ -> {:error, :missing_purchase_token}
    end
  end

  defp product_id(attrs) do
    case attrs["product_id"] || attrs["productId"] || attrs["sku"] do
      value when is_binary(value) and value != "" -> {:ok, value}
      _ -> {:error, :missing_product_id}
    end
  end

  defp package_name do
    case config_value("GOOGLE_PLAY_PACKAGE_NAME", :google_play_package_name) do
      value when is_binary(value) and value != "" -> {:ok, value}
      _ -> {:error, :google_play_package_name_not_configured}
    end
  end

  # Deliberately not read from `attrs`.
  #
  # Taking `"access_token"` from the request body would let a caller of
  # `POST /api/v1/payments/validate/google` choose which credential the server
  # uses for its own server-to-server call to Google. The credential for a
  # server-side call is not an input a client gets to supply. Operators still override it with the configured
  # `GOOGLE_PLAY_ACCESS_TOKEN`.
  defp access_token(_attrs) do
    case config_value("GOOGLE_PLAY_ACCESS_TOKEN", :google_play_access_token) do
      token when is_binary(token) and token != "" -> {:ok, token}
      _ -> service_account_access_token()
    end
  end

  defp service_account_access_token do
    with {:ok, account} <- service_account_json(),
         {:ok, assertion} <- service_account_assertion(account),
         {:ok, body} <-
           post_form(account["token_uri"] || @token_url, [
             {"grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer"},
             {"assertion", assertion}
           ]),
         token when is_binary(token) <- body["access_token"] do
      {:ok, token}
    else
      nil -> {:error, :google_access_token_missing}
      {:error, reason} -> {:error, reason}
    end
  end

  defp service_account_assertion(account) do
    with {:ok, client_email} <- Params.required_binary(account, "client_email"),
         {:ok, private_key} <- Params.required_binary(account, "private_key") do
      token_url = account["token_uri"] || @token_url
      now = System.system_time(:second)

      claims = %{
        "iss" => client_email,
        "scope" => @androidpublisher_scope,
        "aud" => token_url,
        "iat" => now,
        "exp" => now + 3600
      }

      jwk = JOSE.JWK.from_pem(Params.normalize_private_key(private_key))

      {_jws, assertion} =
        jwk
        |> JOSE.JWT.sign(%{"alg" => "RS256", "typ" => "JWT"}, claims)
        |> JOSE.JWS.compact()

      {:ok, assertion}
    end
  rescue
    e ->
      # A malformed service-account key is a config problem; without this the
      # admin only ever sees the opaque atom.
      Logger.error("Google payments: could not sign assertion: #{Exception.message(e)}")
      {:error, :invalid_google_service_account_key}
  end

  defp service_account_json do
    json = config_value("GOOGLE_PLAY_SERVICE_ACCOUNT_JSON", :google_play_service_account_json)

    if present?(json),
      do: Jason.decode(json),
      else: {:error, :google_service_account_not_configured}
  end

  defp verify_rtdn_token(nil) do
    case configured_rtdn_token() do
      value when is_binary(value) and value != "" -> {:error, :invalid_google_rtdn_token}
      _ -> unconfigured_rtdn_result()
    end
  end

  defp verify_rtdn_token("Bearer " <> token) do
    case configured_rtdn_token() do
      value when is_binary(value) and value != "" ->
        if Plug.Crypto.secure_compare(token, value),
          do: :ok,
          else: {:error, :invalid_google_rtdn_token}

      _ ->
        unconfigured_rtdn_result()
    end
  end

  defp verify_rtdn_token(_header), do: {:error, :invalid_google_rtdn_token}

  defp configured_rtdn_token do
    config_value("GOOGLE_PLAY_RTDN_TOKEN", :google_play_rtdn_token)
  end

  # Fail closed in production when no shared token is configured — an unset token
  # would otherwise leave the RTDN webhook unauthenticated. Dev/test stay lenient.
  defp unconfigured_rtdn_result do
    # Defaults to `:prod`, like every other reader of this key. Without the
    # default, a host that never sets it got `nil` — which is not `:prod`, so
    # the lenient branch ran and the notification endpoint was unauthenticated
    # on a production server.
    if Application.get_env(:gamend_web, :environment, :prod) == :prod do
      {:error, :google_rtdn_not_configured}
    else
      :ok
    end
  end

  defp get_json(url, access_token) do
    case http_client().get(url, auth: {:bearer, access_token}) do
      {:ok, %{status: status, body: body}} when status in 200..299 and is_map(body) ->
        {:ok, Params.normalize(body)}

      {:ok, %{status: status, body: body}} ->
        {:error, {:google_play_error, status, body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp post_json(url, access_token, body) do
    case http_client().post(url, auth: {:bearer, access_token}, json: body) do
      {:ok, %{status: status, body: body}} when status in 200..299 ->
        {:ok, if(is_map(body), do: Params.normalize(body), else: %{})}

      {:ok, %{status: status, body: body}} ->
        {:error, {:google_play_error, status, body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp post_form(url, form) do
    case http_client().post(url, form: form) do
      {:ok, %{status: status, body: body}} when status in 200..299 and is_map(body) ->
        {:ok, Params.normalize(body)}

      {:ok, %{status: status, body: body}} ->
        {:error, {:google_oauth_error, status, body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp required_map(map, key) do
    case map[key] do
      value when is_map(value) -> {:ok, Params.normalize(value)}
      _ -> {:error, String.to_atom("missing_#{key}")}
    end
  end

  defp auto_acknowledge? do
    value = config_value("GOOGLE_PLAY_AUTO_ACKNOWLEDGE", :google_play_auto_acknowledge)
    value in [true, "true", "1", @yes]
  end

  defp publisher_base_url do
    config_value("GOOGLE_PLAY_PUBLISHER_BASE_URL", :google_play_publisher_base_url) ||
      @publisher_base_url
  end

  defp http_client do
    Application.get_env(:gamend_core, :payments_http_client, Gamend.HTTP)
  end

  # The app_key is the declared setting name, so this resolves through
  # Gamend.Settings rather than reading the environment twice over.
  defp config_value(_env_key, app_key) do
    Gamend.Settings.get(Gamend.Payments.Settings, app_key)
  end

  defp present?(value), do: is_binary(value) and value != ""

  defp parse_int(value, _default) when is_integer(value), do: value

  defp parse_int(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> default
    end
  end

  defp parse_int(_value, default), do: default
end
