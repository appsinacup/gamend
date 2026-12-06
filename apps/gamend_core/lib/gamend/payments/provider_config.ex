defmodule Gamend.Payments.ProviderConfig do
  @moduledoc """
  Runtime payment-provider configuration helpers.

  `PAYMENTS_ENVIRONMENT` is the single switch that selects sandbox versus
  production provider credentials for this host.
  """

  require Gamend.Payments.PaymentEnvironment, as: PaymentEnvironment
  require Gamend.Payments.StripeIdPrefix, as: StripeIdPrefix

  @environments ~w(production sandbox)

  # The one Stripe API version every request names: the version
  # stripity_stripe is generated against (`Stripe.API`'s `@api_version`), so
  # its parameters and Stripe's answers agree. Not a setting: the code reads
  # one shape of each object (a subscription's period on its items, an
  # invoice's payments in `payments`, its subscription under `parent`), and an
  # older version sends another. Bump it with the SDK, read the changelog for
  # the objects `Gamend.Payments.StripeEvents` reads, and move the webhook
  # endpoint to the same version in the Stripe Dashboard. Managed Payments
  # needs 2025-03-31.basil or later.
  @stripe_api_version "2025-11-17.clover"

  @type environment :: String.t()

  @spec environment() :: environment()
  def environment do
    # An unrecognised value falls back to sandbox rather than production:
    # a typo must never silently take real money.
    Gamend.Payments.Settings
    |> Gamend.Settings.get(:environment)
    |> normalize_environment(PaymentEnvironment.sandbox())
  end

  @spec normalize_environment(term()) :: environment()
  def normalize_environment(value, fallback \\ PaymentEnvironment.production())

  def normalize_environment(value, fallback) when is_atom(value) do
    value |> Atom.to_string() |> normalize_environment(fallback)
  end

  def normalize_environment(value, fallback) when is_binary(value) do
    case value |> String.trim() |> String.downcase() do
      value when value in [PaymentEnvironment.production(), "prod", "live", "real"] ->
        PaymentEnvironment.production()

      value when value in [PaymentEnvironment.sandbox(), PaymentEnvironment.test()] ->
        PaymentEnvironment.sandbox()

      _ ->
        fallback
    end
  end

  def normalize_environment(_value, fallback), do: fallback

  @spec production?() :: boolean()
  def production?, do: environment() == PaymentEnvironment.production()

  @spec environments() :: [String.t()]
  def environments, do: @environments

  @doc """
  The emails, lowercased, whose store test purchases grant on a production
  server (`GAMEND_PAYMENTS_SANDBOX_ACCOUNTS`): App Review's demo account and
  the testers.
  """
  @spec sandbox_accounts() :: [String.t()]
  def sandbox_accounts do
    Gamend.Payments.Settings
    |> Gamend.Settings.get(:sandbox_accounts)
    |> List.wrap()
    |> Enum.map(&String.downcase/1)
  end

  @doc "Whether checkouts go through Stripe Managed Payments (Stripe as merchant of record)."
  @spec stripe_managed_payments?() :: boolean()
  def stripe_managed_payments?,
    do: Gamend.Settings.get(Gamend.Payments.Settings, :stripe_managed_payments) == true

  @spec stripe_secret_key() :: String.t() | nil
  def stripe_secret_key, do: stripe_value(:secret_key)

  @spec stripe_webhook_secret() :: String.t() | nil
  def stripe_webhook_secret, do: stripe_value(:webhook_secret)

  @doc """
  Which server opened a checkout, as its metadata's `gamend_origin` says:
  16 hex characters of a hash of this server's webhook secret, or nil
  without one. Every endpoint on a Stripe account has its own secret, and
  Stripe sends each of them every event, so a server sharing an account with
  another Gamend tells its own checkouts from the other's by it
  (`Gamend.Payments.StripeEvents`). Only a hash: the metadata is visible to
  anyone who can read the Stripe account.
  """
  @spec stripe_checkout_origin() :: String.t() | nil
  def stripe_checkout_origin do
    case stripe_webhook_secret() do
      secret when is_binary(secret) and secret != "" ->
        :sha256
        |> :crypto.hash("gamend checkout origin:" <> secret)
        |> Base.encode16(case: :lower)
        |> binary_part(0, 16)

      _none ->
        nil
    end
  end

  @doc "The Stripe API version every request names, and webhooks are expected in."
  @spec stripe_api_version() :: String.t()
  def stripe_api_version, do: @stripe_api_version

  @doc """
  The release a Stripe API version belongs to (`"clover"` for
  `"2025-11-17.clover"`), or nil for a version older than the named releases.
  Inside one release Stripe only adds; a breaking change starts the next.
  """
  @spec stripe_api_release(String.t() | nil) :: String.t() | nil
  def stripe_api_release(version) when is_binary(version) do
    case String.split(version, ".", parts: 2) do
      [_date, release] when release != "" -> release
      _unnamed -> nil
    end
  end

  def stripe_api_release(_version), do: nil

  @spec stripe_secret_key_source() :: {String.t(), String.t()} | nil
  def stripe_secret_key_source, do: stripe_source(:secret_key)

  @spec stripe_webhook_secret_source() :: {String.t(), String.t()} | nil
  def stripe_webhook_secret_source, do: stripe_source(:webhook_secret)

  @spec stripe_candidate_labels(:secret_key | :webhook_secret) :: [String.t()]
  def stripe_candidate_labels(kind) do
    kind
    |> stripe_candidates(environment())
    |> Enum.map(fn {label, _app_key} -> label end)
  end

  defp stripe_value(kind) do
    case stripe_source(kind) do
      {_source, value} -> value
      nil -> nil
    end
  end

  defp stripe_source(kind) do
    environment = environment()

    kind
    |> stripe_candidates(environment)
    |> Enum.find_value(fn {env_key, app_key} ->
      case Gamend.Settings.get(Gamend.Payments.Settings, app_key) do
        value when is_binary(value) and value != "" ->
          if stripe_value_allowed?(kind, environment, value), do: {env_key, value}

        _ ->
          nil
      end
    end)
  end

  defp stripe_value_allowed?(
         :secret_key,
         PaymentEnvironment.production(),
         StripeIdPrefix.secret_live() <> _rest
       ),
       do: true

  defp stripe_value_allowed?(
         :secret_key,
         PaymentEnvironment.production(),
         StripeIdPrefix.restricted_live() <> _rest
       ),
       do: true

  defp stripe_value_allowed?(
         :secret_key,
         PaymentEnvironment.sandbox(),
         StripeIdPrefix.secret_test() <> _rest
       ),
       do: true

  defp stripe_value_allowed?(
         :secret_key,
         PaymentEnvironment.sandbox(),
         StripeIdPrefix.restricted_test() <> _rest
       ),
       do: true

  defp stripe_value_allowed?(:secret_key, _environment, _value), do: false
  defp stripe_value_allowed?(:webhook_secret, _environment, _value), do: true

  defp stripe_candidates(:secret_key, PaymentEnvironment.production()) do
    [{"GAMEND_PAYMENTS_STRIPE_PRODUCTION_SECRET_KEY", :stripe_production_secret_key}]
  end

  defp stripe_candidates(:secret_key, PaymentEnvironment.sandbox()) do
    [{"GAMEND_PAYMENTS_STRIPE_SANDBOX_SECRET_KEY", :stripe_sandbox_secret_key}]
  end

  defp stripe_candidates(:webhook_secret, PaymentEnvironment.production()) do
    [{"GAMEND_PAYMENTS_STRIPE_PRODUCTION_WEBHOOK_SECRET", :stripe_production_webhook_secret}]
  end

  defp stripe_candidates(:webhook_secret, PaymentEnvironment.sandbox()) do
    [{"GAMEND_PAYMENTS_STRIPE_SANDBOX_WEBHOOK_SECRET", :stripe_sandbox_webhook_secret}]
  end
end
