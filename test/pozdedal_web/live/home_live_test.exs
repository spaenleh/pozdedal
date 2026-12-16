defmodule PozdedalWeb.HomeLiveTest do
  use PozdedalWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Pozdedal.Play

  defp browser(token),
    do: Phoenix.ConnTest.build_conn() |> init_test_session(%{"guest_token" => token})

  test "a first visit asks for a nickname", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/")
    refute has_element?(view, "#create-form")

    view |> form("#nickname-form", guest: %{nickname: "  "}) |> render_submit()
    refute has_element?(view, "#greeting")

    view |> form("#nickname-form", guest: %{nickname: "Ann"}) |> render_submit()
    assert has_element?(view, "#greeting", "Ann")
    assert has_element?(view, "#create-form")
  end

  test "opens a table and goes to it" do
    Play.register_player!("tok-ann", "Ann")
    conn = browser("tok-ann")
    {:ok, view, _} = live(conn, ~p"/")

    assert {:error, {:live_redirect, %{to: "/g/" <> code}}} =
             view |> form("#create-form") |> render_submit()

    {:ok, _lobby, _} = live(conn, ~p"/g/#{code}")

    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#my-game-#{code}")
  end

  test "joins by code" do
    Play.register_player!("tok-bob", "Bob")
    {:ok, view, _} = live(browser("tok-bob"), ~p"/")

    assert {:error, {:live_redirect, %{to: "/g/ABC123"}}} =
             view |> form("#join-form", join: %{code: " abc123 "}) |> render_submit()
  end
end
