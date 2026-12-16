defmodule PozdedalWeb.MatchLiveTest do
  # Match servers run in their own processes and share the sandbox connection.
  use PozdedalWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Pozdedal.Engine.Board
  alias Pozdedal.Play
  alias Pozdedal.Play.Server

  setup do
    on_exit(fn ->
      for {_, pid, _, _} <- DynamicSupervisor.which_children(Pozdedal.Play.Supervisor),
          do: DynamicSupervisor.terminate_child(Pozdedal.Play.Supervisor, pid)
    end)

    ann = Play.register_player!("tok-ann", "Ann")
    {:ok, match} = Play.open(ann)
    %{ann: ann, match: match}
  end

  # A browser holding the given guest token.
  defp browser(token),
    do: Phoenix.ConnTest.build_conn() |> init_test_session(%{"guest_token" => token})

  test "an unknown code sends back home", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/", flash: %{"error" => _}}}} =
             live(conn, ~p"/g/NOPE42")
  end

  test "a newcomer picks a nickname, joins, and the host starts", %{ann: ann, match: match} do
    {:ok, host, _} = live(browser("tok-ann"), ~p"/g/#{match.code}")
    assert has_element?(host, "#invite-url[value$='/g/#{match.code}']")
    assert has_element?(host, "#start-match[disabled]")

    {:ok, guest, _} = live(browser("tok-bob"), ~p"/g/#{String.downcase(match.code)}")
    guest |> form("#join-form", guest: %{nickname: "Bob"}) |> render_submit()
    assert has_element?(guest, "#seat-1", "Bob")
    assert has_element?(guest, "#leave-match")
    refute has_element?(guest, "#start-match")

    # the host's lobby follows over PubSub
    assert has_element?(host, "#seat-1", "Bob")
    host |> element("#start-match") |> render_click()

    assert has_element?(host, "#hand-panel")
    refute has_element?(host, "#waiting")
    assert has_element?(guest, "#hand-panel #waiting", "Ann")

    # the host lays a card; the guest sees it
    {:ok, game} = Server.game(match.id)

    {card, {col, row}, rot} =
      Enum.find_value(game.hands[ann.id], fn card ->
        case Board.legal_placements(game.board, card) do
          [{pos, rot} | _] -> {card, pos, rot}
          [] -> nil
        end
      end)

    host |> element("#hand-#{card.id}") |> render_click()
    for _ <- 1..rot//1, do: host |> element("#rotate-right") |> render_click()
    host |> element("#slot-#{col}-#{row}") |> render_click()
    assert has_element?(host, "#harvest-panel")
    assert has_element?(guest, "#score-0", "1 in hand")

    host |> element("#end-turn") |> render_click()
    refute has_element?(guest, "#waiting")
    assert has_element?(guest, "#hand-panel")
    assert has_element?(host, "#waiting", "Bob")
  end

  test "a spectator watches without a hand; a player rejoins with their cookie",
       %{ann: ann, match: match} do
    {:ok, _} = Play.join(match, Play.register_player!("tok-bob", "Bob"))
    {:ok, _} = Play.start(match, ann)

    {:ok, spectator, _} = live(browser("tok-cy"), ~p"/g/#{match.code}")
    assert has_element?(spectator, "#board")
    assert has_element?(spectator, "#spectating", "Ann")
    refute has_element?(spectator, "#hand-panel")
    refute has_element?(spectator, ".slot-legal")

    {:ok, rejoined, _} = live(browser("tok-bob"), ~p"/g/#{match.code}")
    assert has_element?(rejoined, "#hand-panel #waiting")
  end

  test "a full table can only be watched", %{ann: ann, match: match} do
    for n <- 2..4, do: {:ok, _} = Play.join(match, Play.register_player!("t#{n}", "P#{n}"))

    {:ok, view, _} = live(browser("tok-late"), ~p"/g/#{match.code}")
    assert has_element?(view, "#table-full")
    refute has_element?(view, "#join-match")
    assert ann.id == match.host_id
  end

  test "the host sets the variant and adds a bot; others see a summary", %{match: match} do
    {:ok, host, _} = live(browser("tok-ann"), ~p"/g/#{match.code}")
    {:ok, guest, _} = live(browser("tok-bob"), ~p"/g/#{match.code}")
    refute has_element?(guest, "#settings-form")
    refute has_element?(guest, "#add-bot")

    host
    |> form("#settings-form", settings: %{deck: "generated", hand_size: "3", mode: "easy"})
    |> render_change()

    assert has_element?(host, "#generator-fields")
    assert render(guest) =~ "hand of 3"
    assert has_element?(guest, "#settings-summary", "Easy")

    host |> element("#add-bot") |> render_click()
    assert has_element?(host, "#seat-1", "Bot 1")
    assert has_element?(host, "#remove-bot-1")

    host |> element("#start-match") |> render_click()
    assert has_element?(host, "#board")
    assert has_element?(host, "#score-0", "3 in hand")
    assert has_element?(host, "#score-1", "Bot 1")
  end
end
