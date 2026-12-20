defmodule GamendWeb.AccountChangeApprovalTest do
  # What the website asks before a change to how an account signs in, or its
  # deletion (`Gamend.Accounts.ChangeApproval`). How the emailed code itself
  # behaves is in `GamendWeb.EmailCodeRequiredTest`.
  use GamendWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Gamend.Accounts
  alias Gamend.Accounts.ApiTokens
  alias Gamend.AccountsFixtures
  alias Gamend.SettingsHelpers

  defmodule Exchanger do
    def exchange_discord_code("d-" <> id, _cid, _secret, _redirect),
      do: {:ok, %{"id" => id, "email" => "#{id}@discord.test", "global_name" => "D"}}
  end

  @password "a brand new password"

  setup %{conn: conn} do
    for key <- [:discord_client_id, :google_client_id],
        do: SettingsHelpers.put(:gamend_core, Gamend.OAuth.Providers, key, "cid")

    Application.put_env(:gamend_web, :oauth_exchanger, Exchanger)

    on_exit(fn ->
      SettingsHelpers.delete(:gamend_core, Accounts, :require_email_verification)

      for key <- [:discord_client_id, :google_client_id],
          do: SettingsHelpers.delete(:gamend_core, Gamend.OAuth.Providers, key)

      Application.delete_env(:gamend_web, :oauth_exchanger)
    end)

    user =
      AccountsFixtures.user_fixture()
      |> Ecto.Changeset.change(discord_id: "100", github_id: "200")
      |> Gamend.Repo.update!()

    Accounts.invalidate_user_cache(user)
    %{user: user, conn: conn}
  end

  defp codes(on?),
    do: SettingsHelpers.put(:gamend_core, Accounts, :require_email_verification, on?)

  defp old(conn, user) do
    at = DateTime.add(DateTime.utc_now(:second), -2, :hour)
    log_in_user(conn, user, token_authenticated_at: at)
  end

  defp open(conn, tab \\ "account") do
    {:ok, lv, _} = live(conn, ~p"/users/settings?tab=#{tab}")
    lv
  end

  defp emailed_code(%{email: address}) do
    assert_received {:email, %Swoosh.Email{to: [{_, ^address}], text_body: body}}
    [_, code] = Regex.run(~r/^\s*(\d{6})\s*$/m, body)
    code
  end

  defp enter_code(lv, code),
    do: lv |> form("#email-code-form", email_code: code) |> render_submit()

  # Each change: its tab, and how the page asks for it.
  defp change(:email, lv),
    do: lv |> form("#email_form", user: %{email: "new@example.com"}) |> render_submit()

  defp change(:password, lv) do
    lv
    |> form("#password_form", user: %{password: @password, password_confirmation: @password})
    |> render_submit()
  end

  defp change(:link, lv), do: lv |> element("#link-provider-google") |> render_click()
  defp change(:unlink, lv), do: lv |> element("#unlink-provider-github") |> render_click()
  defp change(:delete, lv), do: lv |> form("#delete-account-form") |> render_submit()

  defp change(:token, lv),
    do: lv |> form("#api-token-form", api_token: %{name: "ci"}) |> render_submit()

  defp tab(:token), do: "api_tokens"
  defp tab(_change), do: "account"

  defp state(user) do
    user = Gamend.Repo.get(Accounts.User, user.id)
    {user.email, user.hashed_password, user.github_id, ApiTokens.count(user.id)}
  end

  for change <- [:email, :password, :link, :unlink, :delete, :token] do
    @change change

    test "#{change}: an old sign-in goes to sign in again and changes nothing", ctx do
      codes(false)
      before = state(ctx.user)
      lv = ctx.conn |> old(ctx.user) |> open(tab(@change))

      change(@change, lv)

      {path, flash} = assert_redirect(lv)
      assert %URI{path: "/users/log_in", query: query} = URI.parse(path)

      assert URI.decode_query(query) ==
               %{"return_to" => "/users/settings?tab=#{tab(@change)}"}

      assert flash["error"] == "Log in again to make this change."
      assert state(ctx.user) == before
      refute_received {:email, _}
    end

    test "#{change}: an old sign-in with a code to enter is not asked to sign in", ctx do
      codes(true)
      before = state(ctx.user)
      lv = ctx.conn |> old(ctx.user) |> open(tab(@change))

      change(@change, lv)
      assert has_element?(lv, "#email-code-dialog")
      assert state(ctx.user) == before

      code = emailed_code(ctx.user)
      enter_code(lv, if(code == "123456", do: "654321", else: "123456"))
      assert has_element?(lv, "#email-code-error")
      assert state(ctx.user) == before

      enter_code(lv, code)
      made(@change, lv, ctx.user)
    end

    test "#{change}: a recent sign-in is enough with no code to ask for", ctx do
      codes(false)
      lv = ctx.conn |> log_in_user(ctx.user) |> open(tab(@change))
      change(@change, lv)
      refute_received {:email, %Swoosh.Email{subject: "Your code to change your account"}}
      made(@change, lv, ctx.user)
    end
  end

  defp made(:email, _lv, _user),
    do: assert_received({:email, %Swoosh.Email{to: [{_, "new@example.com"}]}})

  defp made(:password, lv, _user),
    do: assert(has_element?(lv, "#password_form[phx-trigger-action]"))

  defp made(:link, lv, _user) do
    assert has_element?(lv, "#link-provider-form[phx-trigger-action]")
    assert has_element?(lv, "#link_provider_name[value=google]")
  end

  defp made(:unlink, _lv, user), do: assert(Accounts.get_user!(user.id).github_id == nil)
  defp made(:delete, _lv, user), do: assert(Gamend.Repo.get(Accounts.User, user.id) == nil)
  defp made(:token, _lv, user), do: assert(ApiTokens.count(user.id) == 1)

  test "a guest deletes their account whenever they signed in", %{conn: conn} do
    {:ok, guest} = Accounts.find_or_create_from_device("device-#{System.unique_integer()}")
    change(:delete, conn |> old(guest) |> open())
    assert Gamend.Repo.get(Accounts.User, guest.id) == nil
  end

  test "a guest who sets a password stays signed in to their account", %{conn: conn} do
    {:ok, guest} = Accounts.find_or_create_from_device("device-#{System.unique_integer()}")
    params = %{"email" => "", "password" => @password, "password_confirmation" => @password}

    conn = conn |> old(guest) |> post(~p"/users/update_password", %{"user" => params})
    assert redirected_to(conn) == "/users/settings"
    assert conn |> recycle() |> get(~p"/users/settings") |> html_response(200)
    assert Accounts.get_user!(guest.id).hashed_password
  end

  describe "posted by hand with an old sign-in" do
    setup %{conn: conn, user: user} do
      codes(false)
      %{conn: old(conn, user)}
    end

    test "a password", %{conn: conn, user: user} do
      params = %{
        "email" => user.email,
        "password" => @password,
        "password_confirmation" => @password
      }

      conn = post(conn, ~p"/users/update_password", %{"user" => params})
      assert redirected_to(conn) =~ "/users/log_in?return_to="
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Log in again to make this change."
      assert Accounts.get_user!(user.id).hashed_password == user.hashed_password
    end

    test "a provider to link", %{conn: conn} do
      conn = post(conn, ~p"/users/link_provider", %{provider: "google"})
      assert redirected_to(conn) =~ "/users/log_in?return_to="
    end

    test "the provider's address, with nothing approved", %{conn: conn, user: user} do
      user |> Ecto.Changeset.change(discord_id: nil) |> Gamend.Repo.update!()
      Accounts.invalidate_user_cache(user)

      assert redirected_to(discord(conn, "d-300")) =~ "/users/log_in?return_to="
      assert Gamend.Repo.get(Accounts.User, user.id).discord_id == nil
    end
  end

  test "signing in again with a provider the account has makes the change possible", ctx do
    codes(false)
    # The only way in this account has: no address, so no link or password.
    user = ctx.user |> Ecto.Changeset.change(email: nil) |> Gamend.Repo.update!()
    Accounts.invalidate_user_cache(user)
    conn = old(ctx.conn, user)

    lv = open(conn)
    change(:unlink, lv)
    {path, _flash} = assert_redirect(lv)

    back = conn |> get(path) |> recycle() |> discord("d-100")
    assert redirected_to(back) == "/users/settings?tab=account"

    change(:unlink, back |> recycle() |> open())
    made(:unlink, nil, user)
  end

  test "signing in again over a session another account has since opened starts afresh", ctx do
    conn = old(ctx.conn, ctx.user)
    started = get(conn, "/auth/discord")
    %URI{query: query} = started |> redirected_to() |> URI.parse()
    state = URI.decode_query(query)["state"]

    back =
      build_conn()
      |> log_in_user(AccountsFixtures.user_fixture())
      |> put_session(:oauth_link_conflict, %{"provider" => "google", "user_id" => "x", "at" => 0})
      |> get("/auth/discord/callback", %{code: "d-100", state: state})

    {signed_in, _} = back |> get_session(:user_token) |> Accounts.get_user_by_session_token()
    assert signed_in.id == ctx.user.id
    assert get_session(back, :oauth_link_conflict) == nil
  end

  defp discord(conn, code) do
    started = get(conn, "/auth/discord")
    %URI{query: query} = started |> redirected_to() |> URI.parse()
    state = URI.decode_query(query)["state"]
    started |> recycle() |> get("/auth/discord/callback", %{code: code, state: state})
  end
end
