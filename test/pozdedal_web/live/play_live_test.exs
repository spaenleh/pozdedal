defmodule PozdedalWeb.PlayLiveTest do
  use PozdedalWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Pozdedal.Engine.{Board, CardSetFile, Game}

  @players ["Ann", "Bob"]

  setup_all do
    {:ok, %{cards: cards}} = CardSetFile.load(CardSetFile.original_path())
    %{cards: cards}
  end

  # The same game the page builds from `?seed=` (no card set in the database,
  # so the bundled file is used).
  defp engine_game(cards, seed) do
    {:ok, game} = Game.new(@players, cards, seed: seed)
    game
  end

  defp start(conn, seed, extra \\ %{}) do
    {:ok, view, _html} = live(conn, ~p"/local?seed=#{seed}")

    view
    |> form("#setup-form", setup: Map.merge(%{p1: "Ann", p2: "Bob"}, extra))
    |> render_submit()

    path = assert_patch(view)
    {view, path}
  end

  defp click_pos(view, prefix, {col, row}),
    do: view |> element("##{prefix}-#{col}-#{row}") |> render_click()

  # A first move for Ann: {card, pos, rotation} and a single harvestable target, if any.
  defp first_move(game) do
    for card <- game.hands["Ann"],
        {pos, rot} <- Board.legal_placements(game.board, card) do
      {:ok, laid} = Game.lay(game, "Ann", card.id, pos, rot)

      target =
        Enum.find(Board.positions(laid.board), fn t ->
          t != pos and match?({:ok, _}, Board.validate_harvest(laid.board, pos, [t]))
        end)

      {card, pos, rot, target}
    end
  end

  test "rejects a single player", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/local")

    html = view |> form("#setup-form", setup: %{p1: "Ann"}) |> render_submit()
    assert html =~ "at least two player names"
    refute has_element?(view, "#board")
  end

  test "hides the hand until revealed, then lays a card and ends the turn",
       %{conn: conn, cards: cards} do
    game = engine_game(cards, 7)
    {view, path} = start(conn, 7)

    assert has_element?(view, "#curtain")
    refute has_element?(view, "#hand-panel")
    assert has_element?(view, "#deck-count", "#{length(game.deck)} in deck")

    view |> element("#reveal") |> render_click()
    [{card, pos, rot, _} | _] = first_move(game)

    view |> element("#hand-#{card.id}") |> render_click()
    for _ <- 1..rot//1, do: view |> element("#rotate-right") |> render_click()
    assert has_element?(view, "#slot-#{elem(pos, 0)}-#{elem(pos, 1)}.slot-legal")

    click_pos(view, "slot", pos)
    assert has_element?(view, "#harvest-panel")

    view |> element("#end-turn") |> render_click()
    assert has_element?(view, "#curtain", "Bob")
    assert has_element?(view, "#score-0", "2 in hand")

    # a reload resumes the game, hands hidden again
    {:ok, reloaded, _html} = live(conn, path)
    assert has_element?(reloaded, "#curtain", "Bob")
    assert has_element?(reloaded, "#deck-count", "#{length(game.deck) - 1} in deck")
  end

  test "an unknown game id sends back to the setup page", %{conn: conn} do
    assert {:error, {:live_redirect, %{to: "/local", flash: %{"error" => _}}}} =
             live(conn, ~p"/local/nope")
  end

  test "harvests a reachable matching card", %{conn: conn, cards: cards} do
    {seed, {card, pos, rot, target}} =
      Enum.find_value(1..500, fn seed ->
        move = cards |> engine_game(seed) |> first_move() |> Enum.find(&elem(&1, 3))
        move && {seed, move}
      end)

    {view, _path} = start(conn, seed)
    view |> element("#reveal") |> render_click()
    view |> element("#hand-#{card.id}") |> render_click()
    for _ <- 1..rot//1, do: view |> element("#rotate-right") |> render_click()
    click_pos(view, "slot", pos)

    click_pos(view, "tile", target)
    assert has_element?(view, "#target-#{elem(target, 0)}-#{elem(target, 1)}")

    html = view |> element("#harvest") |> render_click()
    assert html =~ "Ann harvested 1 card(s)"
    assert has_element?(view, "#points-0", "1")
  end

  # A seed whose first turn lets Ann lay `card` and harvest `target`.
  defp harvest_seed(cards) do
    Enum.find_value(1..500, fn seed ->
      move = cards |> engine_game(seed) |> first_move() |> Enum.find(&elem(&1, 3))
      move && {seed, move}
    end)
  end

  defp lay_first(view, {card, pos, rot, _target}) do
    view |> element("#reveal") |> render_click()
    view |> element("#hand-#{card.id}") |> render_click()
    for _ <- 1..rot//1, do: view |> element("#rotate-right") |> render_click()
    click_pos(view, "slot", pos)
  end

  test "easy mode outlines the harvestable cards", %{conn: conn, cards: cards} do
    {seed, {_, _, _, target} = move} = harvest_seed(cards)
    {view, _path} = start(conn, seed, %{mode: "easy"})
    lay_first(view, move)

    assert has_element?(view, "#easy-hint")
    assert has_element?(view, "#hint-#{elem(target, 0)}-#{elem(target, 1)}")
  end

  test "a laid card can be taken back, except in hard mode", %{conn: conn, cards: cards} do
    {seed, {card, _, _, _} = move} = harvest_seed(cards)
    {view, _path} = start(conn, seed)
    lay_first(view, move)

    view |> element("#take-back") |> render_click()
    assert has_element?(view, "#hand-#{card.id}")
    refute has_element?(view, "#harvest-panel")

    {view, _path} = start(conn, seed, %{mode: "hard"})
    lay_first(view, move)
    assert has_element?(view, "#hard-warning")
    refute has_element?(view, "#take-back")
  end

  test "random cards follow the chosen count", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/local?seed=3")
    view |> form("#setup-form", setup: %{deck: "generated"}) |> render_change()
    assert has_element?(view, "#generator-fields")

    view
    |> form("#setup-form",
      setup: %{p1: "Ann", p2: "Bob", deck: "generated", card_count: "30", hand_size: "3"}
    )
    |> render_submit()

    # 30 cards - 4 on the board - 2 hands of 3
    assert has_element?(view, "#deck-count", "20 in deck")
  end

  test "a bot seat plays its own turns and needs no curtain", %{conn: conn, cards: cards} do
    {seed, move} = harvest_seed(cards)
    {view, _path} = start(conn, seed, %{p2: "", b2: "true"})

    refute has_element?(view, "#curtain")
    assert has_element?(view, "#score-1", "Bot 1")

    {card, pos, rot, _} = move
    view |> element("#hand-#{card.id}") |> render_click()
    for _ <- 1..rot//1, do: view |> element("#rotate-right") |> render_click()
    click_pos(view, "slot", pos)
    view |> element("#end-turn") |> render_click()

    assert await(view, "#hand-panel:not(:has(#waiting))")
    assert has_element?(view, "#score-0.is-current")

    # what the bot did is summed up and can be replayed
    assert has_element?(view, "#recaps", "Bot 1")
    assert has_element?(view, "#recaps", "laid")
    assert has_element?(view, "#replay")
    assert has_element?(view, "#board .pz-lay #recap-laid")
  end

  # A hand card's picture, without its (size) classes.
  defp drawing(view, card),
    do:
      view
      |> element("#hand-#{card.id} svg")
      |> render()
      |> String.replace(~r/ class="[^"]*"/, "")

  test "selecting another card starts it upright", %{conn: conn, cards: cards} do
    game = engine_game(cards, 7)
    {view, _path} = start(conn, 7)
    view |> element("#reveal") |> render_click()
    [a, b | _] = game.hands["Ann"]

    upright = drawing(view, b)

    view |> element("#hand-#{a.id}") |> render_click()
    view |> element("#rotate-right") |> render_click()
    view |> element("#hand-#{b.id}") |> render_click()
    assert drawing(view, b) == upright

    # and so does the same card picked up again
    view |> element("#rotate-right") |> render_click()
    refute drawing(view, b) == upright
    view |> element("#hand-#{b.id}") |> render_click()
    view |> element("#hand-#{b.id}") |> render_click()
    assert drawing(view, b) == upright
  end

  test "everyone being a bot is refused", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/local")
    html = view |> form("#setup-form", setup: %{b1: "true", b2: "true"}) |> render_submit()
    assert html =~ "must be a person"
  end

  # Bot moves arrive as timer messages; re-render until `selector` shows up.
  defp await(view, selector, tries \\ 100) do
    cond do
      has_element?(view, selector) -> true
      tries == 0 -> false
      true -> Process.sleep(10) && await(view, selector, tries - 1)
    end
  end

  test "hard mode ends the turn on a wrong claim", %{conn: conn, cards: cards} do
    {seed, move, bad} = bad_claim_seed(cards)
    {view, _path} = start(conn, seed, %{mode: "hard"})
    lay_first(view, move)

    click_pos(view, "tile", bad)
    html = view |> element("#harvest") |> render_click()
    assert html =~ "turn over"
    assert has_element?(view, "#curtain", "Bob")
    assert has_element?(view, "#points-0", "0")
  end

  defp bad_claim_seed(cards) do
    Enum.find_value(1..500, fn seed ->
      game = engine_game(cards, seed)

      Enum.find_value(first_move(game), fn {card, pos, rot, _} = move ->
        {:ok, laid} = Game.lay(game, "Ann", card.id, pos, rot)

        bad =
          Enum.find(Board.positions(laid.board), fn t ->
            t != pos and
              Board.validate_harvest(laid.board, pos, [t]) == {:error, :no_common_treasure}
          end)

        bad && {seed, move, bad}
      end)
    end)
  end

  test "explains a wrong claim and lets the player retry", %{conn: conn, cards: cards} do
    {seed, {card, pos, rot, _}, bad} =
      Enum.find_value(1..500, fn seed ->
        game = engine_game(cards, seed)

        Enum.find_value(first_move(game), fn {card, pos, rot, _} = move ->
          {:ok, laid} = Game.lay(game, "Ann", card.id, pos, rot)

          bad =
            Enum.find(Board.positions(laid.board), fn t ->
              t != pos and
                Board.validate_harvest(laid.board, pos, [t]) == {:error, :no_common_treasure}
            end)

          bad && {seed, move, bad}
        end)
      end)

    {view, _path} = start(conn, seed)
    view |> element("#reveal") |> render_click()
    view |> element("#hand-#{card.id}") |> render_click()
    for _ <- 1..rot//1, do: view |> element("#rotate-right") |> render_click()
    click_pos(view, "slot", pos)

    click_pos(view, "tile", bad)
    html = view |> element("#harvest") |> render_click()
    assert html =~ "same treasure"
    assert has_element?(view, "#harvest-panel")

    # deselect and give up harvesting
    click_pos(view, "tile", bad)
    view |> element("#end-turn") |> render_click()
    assert has_element?(view, "#curtain", "Bob")
  end
end
