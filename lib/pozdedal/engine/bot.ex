defmodule Pozdedal.Engine.Bot do
  @moduledoc """
  A computer player, at one of three levels (`t:level/0`):

    * `:beginner` lays a random card at a random legal spot, overlooks half
      of its harvests and otherwise takes a random valid group;
    * `:casual` weighs only some of its possible lays (about a third), keeps
      the best of those, overlooks a fifth of its harvests and does not
      always take the largest group;
    * `:expert` tries every card of its hand at every legal spot and
      rotation, keeps a lay that allows the largest harvest (ties broken at
      random) and always claims that harvest.

  At every level it claims only valid harvests and passes only when no card
  fits.
  """

  alias Pozdedal.Engine.{Board, Game, HarvestSearch}

  @type level :: :beginner | :casual | :expert

  @levels [:beginner, :casual, :expert]

  @doc "The levels, weakest first."
  def levels, do: @levels

  @doc """
  The move the bot plays for `player`, who must be the current player.
  Options: `:level` (default `:expert`) and `:rng`, a `:rand` state for the
  random choices (seeded afresh when absent).
  """
  @spec choose(Game.t(), Game.player(), keyword()) :: Game.move()
  def choose(game, player, opts \\ []) do
    level = Keyword.get(opts, :level, :expert)
    rng = Keyword.get(opts, :rng) || :rand.seed_s(:exsss)
    {move, _rng} = decide(game, player, level, rng)
    move
  end

  defp decide(%Game{phase: :harvest} = game, _player, :expert, rng) do
    case HarvestSearch.best(game.board, game.laid_pos) do
      [] -> {:end_turn, rng}
      targets -> {{:harvest, targets}, rng}
    end
  end

  defp decide(%Game{phase: :harvest} = game, _player, level, rng) do
    {overlook, largest} = if level == :beginner, do: {0.5, 0.0}, else: {0.2, 0.5}
    {x, rng} = :rand.uniform_s(rng)

    case x >= overlook && HarvestSearch.valid_groups(game.board, game.laid_pos) do
      groups when groups in [false, []] ->
        {:end_turn, rng}

      [best | _] = groups ->
        {y, rng} = :rand.uniform_s(rng)
        {group, rng} = if y < largest, do: {best, rng}, else: pick(groups, rng)
        {{:harvest, group}, rng}
    end
  end

  defp decide(%Game{phase: :lay} = game, player, level, rng) do
    options =
      for card <- game.hands[player],
          {pos, rotation} <- Board.legal_placements(game.board, card),
          do: {card, pos, rotation}

    case options do
      [] -> {:pass, rng}
      _ -> lay(game.board, options, level, rng)
    end
  end

  defp lay(_board, options, :beginner, rng) do
    {option, rng} = pick(options, rng)
    {lay_move(option), rng}
  end

  defp lay(board, options, :casual, rng) do
    {seen, rng} = Enum.flat_map_reduce(options, rng, &glimpse/2)
    seen = if seen == [], do: options, else: seen
    best_lay(board, seen, rng)
  end

  defp lay(board, options, :expert, rng), do: best_lay(board, options, rng)

  defp glimpse(option, rng) do
    {x, rng} = :rand.uniform_s(rng)
    {if(x < 0.35, do: [option], else: []), rng}
  end

  defp best_lay(board, options, rng) do
    scored =
      for {card, pos, rotation} = option <- options do
        {:ok, board} = Board.place(board, pos, card, rotation)
        {length(HarvestSearch.best(board, pos)), option}
      end

    best = scored |> Enum.map(&elem(&1, 0)) |> Enum.max()
    {option, rng} = pick(for({^best, option} <- scored, do: option), rng)
    {lay_move(option), rng}
  end

  defp lay_move({card, pos, rotation}), do: {:lay, card.id, pos, rotation}

  defp pick(list, rng) do
    {index, rng} = :rand.uniform_s(length(list), rng)
    {Enum.at(list, index - 1), rng}
  end
end
