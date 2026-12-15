defmodule GamendWeb.EmailCodeRequiredTest do
  # Every way to put a new sign-in on an account, with
  # `auth.require_email_verification` on: a session alone adds none of them,
  # and the code emailed to the account's current address adds one.
  use GamendWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  require Ecto.Query

  alias Gamend.Accounts
  alias Gamend.Accounts.ApiTokens
  alias Gamend.Accounts.LoginLockouts
  alias Gamend.AccountsFixtures
  alias Gamend.SettingsHelpers
  alias GamendWeb.Auth.Guardian

  defmodule Exchanger do
    def exchange_discord_code("d-" <> id, _cid, _secret, _redirect),
      do: {:ok, %{"id" => id, "email" => "#{id}@discord.test", "global_name" => "D"}}

    def exchange_steam_ticket("t-" <> id, _opts), do: {:ok, %{"id" => id, "display_name" => "S"}}
    def exchange_apple_code("a-" <> id, _cid, _secret, _redirect), do: {:ok, %{"sub" => id}}
  end

  defmodule Tokeninfo do
    def get(_url, opts) do
      "g-" <> id = opts[:params].id_token

      {:ok,
       %{
         status: 200,
         body: %{
           "sub" => id,
           "aud" => "webcid",
           "iss" => "https://accounts.google.com",
           "expires_in" => "3600"
         }
       }}
    end
  end

  @providers [
    discord_client_id: "cid",
    google_client_id: "cid",
    apple_client_id: "cid",
    steam_api_key: "key",
    google_web_client_id: "webcid",
    apple_ios_client_id: "ios"
  ]

  setup do
    SettingsHelpers.put(:gamend_core, Accounts, :require_email_verification, true)

    for {key, value} <- @providers,
        do: SettingsHelpers.put(:gamend_core, Gamend.OAuth.Providers, key, value)

    Application.put_env(:gamend_web, :oauth_exchanger, Exchanger)
    Application.put_env(:gamend_core, :google_tokeninfo_client, Tokeninfo)

    user = AccountsFixtures.user_fixture()

    on_exit(fn ->
      SettingsHelpers.delete(:gamend_core, Accounts, :require_email_verification)

      for {key, _} <- @providers,
          do: SettingsHelpers.delete(:gamend_core, Gamend.OAuth.Providers, key)

      Application.delete_env(:gamend_web, :oauth_exchanger)
      Application.delete_env(:gamend_core, :google_tokeninfo_client)
      LoginLockouts.clear(user.email)
    end)

    %{user: user}
  end

  defp api(user) do
    {:ok, token, _} = Guardian.encode_and_sign(user)
    put_req_header(build_conn(), "authorization", "Bearer " <> token)
  end

  defp code(user) do
    assert json_response(post(api(user), "/api/v1/me/email_code"), 200) == %{"ok" => true}
    emailed_code(user)
  end

  defp emailed_code(%{email: address}) do
    assert_received {:email, %Swoosh.Email{to: [{_, ^address}], text_body: body}}
    [_, code] = Regex.run(~r/^\s*(\d{6})\s*$/m, body)
    code
  end

  defp wrong(code), do: if(code == "123456", do: "654321", else: "123456")

  defp sign_ins(user) do
    user = Accounts.get_user!(user.id)

    {user.email, user.hashed_password, user.discord_id, user.google_id, user.apple_id,
     user.steam_id, user.device_id}
  end

  describe "the API" do
    for {name, method, path, params} <- [
          {"email", :post, "/api/v1/me/email", %{email: "thief@example.com"}},
          {"password", :patch, "/api/v1/me/password",
           %{password: "long enough pass", password_confirmation: "long enough pass"}},
          {"provider code", :post, "/api/v1/me/providers/discord", %{code: "d-1"}},
          {"Steam ticket", :post, "/api/v1/me/providers/steam", %{code: "t-1"}},
          {"Google ID token", :post, "/api/v1/me/providers/google/id_token", %{id_token: "g-1"}},
          {"Apple on iOS", :post, "/api/v1/me/providers/apple/ios", %{code: "a-1"}},
          {"provider page", :post, "/api/v1/me/providers/discord/authorize", %{}},
          {"device", :post, "/api/v1/me/device", %{device_id: "thief-device-1"}}
        ] do
      @method method
      @path path
      @params params

      test "#{name} takes the code", %{user: user} do
        before = sign_ins(user)
        call = &dispatch(api(user), GamendWeb.Endpoint, @method, @path, Map.merge(@params, &1))

        assert json_response(call.(%{}), 403)["error"] == "email_code_required"
        code = code(user)
        assert json_response(call.(%{email_code: wrong(code)}), 422)["error"] == "wrong_code"
        assert sign_ins(user) == before
        refute_received {:email, _}

        assert json_response(call.(%{email_code: code}), 200)
      end
    end

    test "too many wrong codes lock it", %{user: user} do
      code = code(user)
      ask = &post(api(user), "/api/v1/me/device", %{device_id: "device-123", email_code: &1})

      for _ <- 1..Gamend.Settings.get(Accounts, :lockout_attempts), do: ask.(wrong(code))

      conn = ask.(code)
      assert json_response(conn, 429)["error"] == "account_locked"
      assert [_] = get_resp_header(conn, "retry-after")
      assert json_response(post(api(user), "/api/v1/me/email_code"), 429)
    end

    test "input the change refuses anyway spends no code", %{user: user} do
      code = code(user)

      assert json_response(
               post(api(user), "/api/v1/me/email", %{email: "no", email_code: code}),
               422
             )["error"] == "validation_failed"

      params = %{email: "new-#{System.unique_integer([:positive])}@example.com", email_code: code}
      assert json_response(post(api(user), "/api/v1/me/email", params), 200)
    end

    test "a guest is not asked, and has no address to send one to" do
      {:ok, guest} = Accounts.find_or_create_from_device("device-#{System.unique_integer()}")

      assert json_response(post(api(guest), "/api/v1/me/email_code"), 403)["error"] ==
               "email_not_confirmed"

      assert json_response(post(api(guest), "/api/v1/me/providers/discord", %{code: "d-9"}), 200)
    end
  end

  describe "the website" do
    defp enter_code(lv, code),
      do: lv |> form("#email-code-form", email_code: code) |> render_submit()

    test "an email change", %{conn: conn, user: user} do
      {:ok, lv, _} = live(log_in_user(conn, user), ~p"/users/settings")

      refute has_element?(lv, "#email-code-dialog")
      lv |> form("#email_form", user: %{email: "x@example.com"}) |> render_submit()
      assert has_element?(lv, "#email-code-dialog")
      code = emailed_code(user)

      enter_code(lv, wrong(code))
      assert has_element?(lv, "#email-code-error")
      refute_received {:email, _}

      enter_code(lv, code)
      refute has_element?(lv, "#email-code-dialog")
      assert_received {:email, %Swoosh.Email{to: [{_, "x@example.com"}]}}
    end

    test "a change refused anyway asks for no code", %{conn: conn, user: user} do
      {:ok, lv, _} = live(log_in_user(conn, user), ~p"/users/settings")
      lv |> form("#email_form", user: %{email: "no"}) |> render_submit()
      refute has_element?(lv, "#email-code-dialog")
      refute_received {:email, _}
    end

    test "cancelling makes no change, and Save asks for the same code", ctx do
      {:ok, lv, _} = live(log_in_user(ctx.conn, ctx.user), ~p"/users/settings")

      save = fn ->
        lv |> form("#email_form", user: %{email: "z@example.com"}) |> render_submit()
      end

      save.()
      code = emailed_code(ctx.user)
      lv |> element("#email-code-dialog .modal-backdrop") |> render_click()
      refute has_element?(lv, "#email-code-dialog")

      # Older than the minute between emails, still good.
      Gamend.Repo.update_all(
        Gamend.Accounts.UserToken
        |> Ecto.Query.where(user_id: ^ctx.user.id, context: "verify_code"),
        set: [inserted_at: DateTime.add(DateTime.utc_now(:second), -2, :minute)]
      )

      save.()
      refute_received {:email, _}
      enter_code(lv, code)
      assert_received {:email, %Swoosh.Email{to: [{_, "z@example.com"}]}}
    end

    test "a password typed, then the code in the popup", %{conn: conn, user: user} do
      conn = log_in_user(conn, user)
      {:ok, lv, _} = live(conn, ~p"/users/settings")
      password = "a brand new password"

      form =
        form(lv, "#password_form",
          user: %{email: user.email, password: password, password_confirmation: password}
        )

      refute render_submit(form) =~ "phx-trigger-action"
      code = emailed_code(user)
      enter_code(lv, wrong(code))
      assert has_element?(lv, "#email-code-error")

      # The right one is checked here and spent by the POST.
      assert enter_code(lv, code) =~ "phx-trigger-action"
      assert has_element?(lv, "#password_email_code[value='#{code}']")

      conn = follow_trigger_action(form, conn)
      assert redirected_to(conn) == ~p"/users/settings"
      assert Accounts.get_user_by_email_and_password(user.email, password)
      assert Accounts.verify_email_code(user, code) == {:error, :wrong_code}
    end

    test "a Link button, then the code in the popup", %{conn: conn, user: user} do
      conn = log_in_user(conn, user)
      {:ok, lv, _} = live(conn, ~p"/users/settings")

      lv |> element("#link-provider-discord") |> render_click()
      enter_code(lv, emailed_code(user))

      conn = follow_trigger_action(form(lv, "#link-provider-form"), conn)
      assert redirected_to(conn) == "/auth/discord"
    end

    test "a password change posted by hand", %{conn: conn, user: user} do
      conn = log_in_user(conn, user)
      password = "a brand new password"

      params = %{
        "user" => %{
          "email" => user.email,
          "password" => password,
          "password_confirmation" => password
        }
      }

      refused = post(conn, ~p"/users/update_password", params)
      assert redirected_to(refused) == ~p"/users/settings"
      assert Phoenix.Flash.get(refused.assigns.flash, :error)
      assert Accounts.get_user!(user.id).hashed_password == nil

      code = code(user)
      changed = post(conn, ~p"/users/update_password", Map.put(params, "email_code", code))
      assert redirected_to(changed) == ~p"/users/settings"
      assert Accounts.get_user_by_email_and_password(user.email, password)
    end

    test "an API token", %{conn: conn, user: user} do
      {:ok, lv, _} = live(log_in_user(conn, user), ~p"/users/settings?tab=api_tokens")

      lv |> form("#api-token-form", api_token: %{name: "ci"}) |> render_submit()
      assert ApiTokens.list(user.id) == []

      enter_code(lv, emailed_code(user))
      assert has_element?(lv, "#api-token-value")
    end

    test "linking a provider is approved for one account, provider and time", ctx do
      conn = log_in_user(ctx.conn, ctx.user)

      callback = fn conn, id ->
        state = oauth_state(conn)
        get(recycle(conn), "/auth/discord/callback", %{code: "d-#{id}", state: state})
      end

      # The link in the address bar, with nothing approved.
      refused = conn |> get("/auth/discord") |> callback.("20")
      assert redirected_to(refused) == ~p"/users/settings"
      assert Phoenix.Flash.get(refused.assigns.flash, :error)
      assert Accounts.get_user!(ctx.user.id).discord_id == nil

      assert post(conn, ~p"/users/link_provider", %{provider: "discord", email_code: "000000"})
             |> redirected_to() == ~p"/users/settings"

      code = code(ctx.user)

      approved =
        post(conn, ~p"/users/link_provider", %{provider: "discord", email_code: code})

      assert redirected_to(approved) == "/auth/discord"

      linked = approved |> recycle() |> get("/auth/discord") |> callback.("21")
      assert redirected_to(linked) =~ "/users/settings"
      assert Accounts.get_user!(ctx.user.id).discord_id == "21"
    end

    test "an approval for one provider links no other", %{conn: conn, user: user} do
      conn = log_in_user(conn, user)
      params = %{provider: "google", email_code: code(user)}
      approved = post(conn, ~p"/users/link_provider", params)
      started = approved |> recycle() |> get("/auth/discord")

      get(recycle(started), "/auth/discord/callback", %{code: "d-30", state: oauth_state(started)})

      assert Accounts.get_user!(user.id).discord_id == nil
    end

    test "a flow started signed out links nothing to the account signed in since", ctx do
      started = get(ctx.conn, "/auth/discord")

      ctx.conn
      |> log_in_user(ctx.user)
      |> get("/auth/discord/callback", %{code: "d-40", state: oauth_state(started)})

      assert Accounts.get_user!(ctx.user.id).discord_id == nil
    end

    test "Steam, whose flow has no state row", %{conn: conn, user: user} do
      conn = log_in_user(conn, user)
      auth = %{uid: 880_001, info: %{nickname: "s", urls: %{}}}

      back = fn conn ->
        conn |> assign(:ueberauth_auth, auth) |> get("/auth/steam/callback")
      end

      back.(conn)
      assert Accounts.get_user!(user.id).steam_id == nil

      conn
      |> post(~p"/users/link_provider", %{provider: "steam", email_code: code(user)})
      |> recycle()
      |> back.()

      assert Accounts.get_user!(user.id).steam_id == "880001"
    end

    test "Save asks for nothing with the setting off", %{conn: conn, user: user} do
      SettingsHelpers.put(:gamend_core, Accounts, :require_email_verification, false)
      {:ok, lv, _} = live(log_in_user(conn, user), ~p"/users/settings")

      lv |> form("#email_form", user: %{email: "w@example.com"}) |> render_submit()
      refute has_element?(lv, "#email-code-dialog")
      assert_received {:email, %Swoosh.Email{to: [{_, "w@example.com"}]}}
    end

    defp oauth_state(conn) do
      conn
      |> redirected_to()
      |> URI.parse()
      |> Map.fetch!(:query)
      |> URI.decode_query()
      |> Map.fetch!("state")
    end
  end

  test "an email change takes a recent sign-in, whatever the setting", %{conn: conn, user: user} do
    SettingsHelpers.put(:gamend_core, Accounts, :require_email_verification, false)
    old = DateTime.add(DateTime.utc_now(:second), -2, :hour)
    conn = log_in_user(conn, user, token_authenticated_at: old)
    {:ok, lv, _} = live(conn, ~p"/users/settings")

    lv |> form("#email_form", user: %{email: "y@example.com"}) |> render_submit()
    {path, _flash} = assert_redirect(lv)
    assert path =~ "/users/log_in"
    refute_received {:email, _}
    assert html_response(get(conn, path), 200)
  end
end
