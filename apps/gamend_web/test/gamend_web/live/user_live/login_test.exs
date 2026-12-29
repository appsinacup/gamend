defmodule GamendWeb.UserLive.LoginTest do
  use GamendWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Gamend.AccountsFixtures

  describe "login page" do
    test "remember me is one checkbox, on by default, beside a single submit", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log_in")

      assert has_element?(
               lv,
               "#login_form_password input[type=checkbox][name='user[remember_me]'][checked]"
             )

      # The unchecked box must still post a value, or "false" never arrives.
      assert has_element?(
               lv,
               "#login_form_password input[type=hidden][name='user[remember_me]'][value=false]"
             )

      assert lv |> element("button[form=login_form_password]") |> render() =~ "Log in"
    end

    test "says what signing in agrees to, with both pages linked", %{conn: conn} do
      for path <- [~p"/users/log_in", ~p"/users/register"] do
        {:ok, lv, _html} = live(conn, path)

        assert has_element?(lv, ~s(p a.link[href="/terms"]), "Terms")
        assert has_element?(lv, ~s(p a.link[href="/privacy"]), "Privacy Policy")

        assert lv
               |> element("p", "By continuing")
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.text() ==
                 "By continuing you agree to the Terms and the Privacy Policy."
      end
    end

    test "forgot password points at the login code", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log_in")

      assert has_element?(lv, "#forgot_password_link[phx-click]")
      assert has_element?(lv, "#forgot_password_hint.hidden", "login code")
    end
  end

  describe "user login - emailed code" do
    # The address is typed in the password's form, and the code's form sends it.
    defp ask_for_code(lv, email) do
      lv
      |> element(~s(#login_form_password input[name="user[email]"]))
      |> render_change(%{user: %{email: email}})

      lv |> form("#login_form_code") |> render_submit()
      assert_patch(lv, ~p"/users/log_in?step=code")
      render(lv)
    end

    defp emailed_code(email) do
      assert %{success: _} = Oban.drain_queue(queue: :mailers)
      assert_received {:email, %Swoosh.Email{to: [{_, ^email}], text_body: body}}
      [_, code] = Regex.run(~r/^\s*(\d{6})\s*$/m, body)
      {code, body}
    end

    test "the code emailed, typed on the page, signs in", %{conn: conn} do
      user = user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/log_in")

      assert ask_for_code(lv, user.email) =~ "We sent a code to #{user.email}."
      {code, _body} = emailed_code(user.email)

      # The address goes along in a hidden field, which a browser posts.
      assert has_element?(
               lv,
               ~s(#login_form_enter_code input[name="user[email]"][value="#{user.email}"])
             )

      lv |> form("#login_form_enter_code", user: %{code: code}) |> render_submit()
      assert has_element?(lv, "#login_form_enter_code[phx-trigger-action]")
      conn = post(conn, ~p"/users/log_in", %{"user" => %{"email" => user.email, "code" => code}})

      assert redirected_to(conn) == ~p"/"
      assert Plug.Conn.get_session(conn, :user_token)
    end

    test "the email has a link that signs in too", %{conn: conn} do
      user = user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/users/log_in")
      ask_for_code(lv, user.email)

      {_code, body} = emailed_code(user.email)
      [_, token] = Regex.run(~r"/users/log_in/([\w-]+)", body)
      conn = post(conn, ~p"/users/log_in", %{"user" => %{"token" => token}})

      assert redirected_to(conn) == ~p"/"
    end

    test "a wrong code comes back to the code, the address kept", %{conn: conn} do
      user = user_fixture()

      conn =
        post(conn, ~p"/users/log_in", %{"user" => %{"email" => user.email, "code" => "12"}})

      assert redirected_to(conn) == ~p"/users/log_in?step=code"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Wrong or expired code."
      assert Phoenix.Flash.get(conn.assigns.flash, :email) == user.email
    end

    test "says the same for an address with no account", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log_in")

      assert ask_for_code(lv, "nobody@example.com") =~ "We sent a code to nobody@example.com."
      assert %{success: 0} = Oban.drain_queue(queue: :mailers)
    end

    test "with no address, asks for one", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log_in")
      lv |> form("#login_form_code") |> render_submit()

      assert has_element?(lv, "#login_email_missing")
    end

    test "the code's page opened with no address asks for it", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log_in?step=code")

      assert has_element?(lv, "#login_form_enter_code input[type=email]")
      refute has_element?(lv, "#login_form_code")
    end
  end

  describe "user login - password" do
    test "redirects if user logs in with valid credentials", %{conn: conn} do
      user = user_fixture() |> set_password()

      {:ok, lv, _html} = live(conn, ~p"/users/log_in")

      form =
        form(lv, "#login_form_password",
          user: %{email: user.email, password: valid_user_password(), remember_me: true}
        )

      conn = submit_form(form, conn)

      assert redirected_to(conn) == ~p"/"
    end

    test "redirects to login page with a flash error if credentials are invalid", %{
      conn: conn
    } do
      {:ok, lv, _html} = live(conn, ~p"/users/log_in")

      form =
        form(lv, "#login_form_password", user: %{email: "test@email.com", password: "123456"})

      render_submit(form, %{user: %{remember_me: true}})

      conn = follow_trigger_action(form, conn)
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Failed"
      assert redirected_to(conn) == ~p"/users/log_in"
    end
  end

  describe "login navigation" do
    test "redirects to registration page when the Register button is clicked", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log_in")

      {:ok, _login_live, login_html} =
        lv
        |> element("main a", "Register")
        |> render_click()
        |> follow_redirect(conn, ~p"/users/register")

      assert login_html =~ "Register"
    end
  end

  describe "re-authentication (sudo mode)" do
    setup %{conn: conn} do
      user = user_fixture()
      %{user: user, conn: log_in_user(conn, user)}
    end

    test "shows login page with email filled in", %{conn: conn, user: user} do
      {:ok, lv, _html} = live(conn, ~p"/users/log_in")

      refute has_element?(lv, "main a", "Register")
      assert has_element?(lv, ~s(#login_form_password_email[type=email][value="#{user.email}"]))
    end
  end
end
