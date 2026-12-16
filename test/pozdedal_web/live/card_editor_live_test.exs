defmodule PozdedalWeb.CardEditorLiveTest do
  use PozdedalWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Pozdedal.Catalog
  alias Pozdedal.Engine.CardSetFile

  setup do
    {:ok, set} = Catalog.import_file(CardSetFile.original_path())
    %{set: set}
  end

  test "lists card sets", %{conn: conn, set: set} do
    {:ok, view, _html} = live(conn, ~p"/editor")
    assert has_element?(view, "#card-sets a[href='/editor/#{set.id}']")
  end

  test "shows every card and edits the selected one", %{conn: conn, set: set} do
    {:ok, view, _html} = live(conn, ~p"/editor/#{set.id}?card=o01")

    assert view
           |> element("#card-grid")
           |> render()
           |> LazyHTML.from_fragment()
           |> LazyHTML.query("a")
           |> Enum.count() == 50

    refute has_element?(view, "#save-card:not([disabled])")

    # o01 row 0 is "#####": open the top-left corner
    view |> element("#card-canvas rect[phx-value-x='0'][phx-value-y='0']") |> render_click()
    assert has_element?(view, "#save-card:not([disabled])")

    view |> element("#save-card") |> render_click()
    card = set |> Ash.load!(:cards) |> Map.fetch!(:cards) |> hd()
    assert hd(card.rows) == ".####"
  end

  test "moves a treasure and changes its kind", %{conn: conn, set: set} do
    {:ok, view, _html} = live(conn, ~p"/editor/#{set.id}?card=o01")

    view |> element("#move-t1") |> render_click()
    view |> element("#card-canvas rect[phx-value-x='1'][phx-value-y='1']") |> render_click()
    view |> form("#kinds-form", %{"t2" => "owl"}) |> render_change()
    view |> element("#save-card") |> render_click()

    card = set |> Ash.load!(:cards) |> Map.fetch!(:cards) |> hd()
    assert Enum.at(card.rows, 1) == ".1..#"
    assert card.treasures == [:map, :owl]
  end
end
