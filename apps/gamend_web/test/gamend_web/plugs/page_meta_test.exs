defmodule GamendWeb.Plugs.PageMetaTest do
  use GamendWeb.ConnCase, async: false

  defmodule Provider do
    @behaviour GamendWeb.PageMeta.Provider

    @impl true
    def meta("/privacy"), do: [{"apple-itunes-app", "app-id=1"}]
    def meta(_path), do: []
  end

  setup do
    held = Application.get_env(:gamend_web, :page_meta_provider)
    Application.put_env(:gamend_web, :page_meta_provider, Provider)

    on_exit(fn ->
      if held,
        do: Application.put_env(:gamend_web, :page_meta_provider, held),
        else: Application.delete_env(:gamend_web, :page_meta_provider)
    end)
  end

  test "a provider's own tags are in the head of the page it names them for", %{conn: conn} do
    assert conn |> get("/privacy") |> html_response(200) =~
             ~s|<meta name="apple-itunes-app" content="app-id=1">|

    refute conn |> get("/terms") |> html_response(200) =~ "apple-itunes-app"
  end
end
