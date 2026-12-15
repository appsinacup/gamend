defmodule GamendWeb.Plugs.ApiLocaleTest do
  @moduledoc """
  An API call answers in the language its `Accept-Language` names, so the
  quests', boards' and tournaments' titles come back as the site shows them.
  """
  use GamendWeb.ConnCase, async: false

  alias GamendWeb.Plugs.LocalePath

  describe "api_locale/1" do
    test "the first served tag by weight, a region falling back to its base" do
      assert LocalePath.api_locale(["pt-BR"]) == "pt_BR"
      assert LocalePath.api_locale(["zh-CN"]) == "zh_CN"
      assert LocalePath.api_locale(["es-MX,fr;q=0.5"]) == "es"
      assert LocalePath.api_locale(["xx, de;q=0.4, fr;q=0.9"]) == "fr"
      assert LocalePath.api_locale(["fr;q=0, it"]) == "it"
    end

    test "none served, none sent or nonsense is the default" do
      assert LocalePath.api_locale([]) == "en"
      assert LocalePath.api_locale(["xx-YY, zz"]) == "en"
      assert LocalePath.api_locale([";;,q=abc"]) == "en"
    end
  end

  test "a call runs in the language it asks for", %{conn: conn} do
    asked =
      conn
      |> put_req_header("accept-language", "es-ES,es;q=0.9")
      |> get("/api/v1/leaderboards")

    assert json_response(asked, 200)
    assert asked.assigns.locale == "es"

    plain = get(build_conn(), "/api/v1/leaderboards")
    assert json_response(plain, 200)
    assert plain.assigns.locale == "en"
  end
end
