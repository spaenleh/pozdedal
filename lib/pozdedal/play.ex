defmodule Pozdedal.Play do
  @moduledoc """
  Online play: guest players, matches (lobby, then game), seats and the move
  log. A running match is served by a `Pozdedal.Play.Server`; changes are
  broadcast on `topic/1`:

    * `:lobby` — seats or status changed, reload the match
    * `{:game, game, {player, move}}` — a move was played
  """

  use Ash.Domain, otp_app: :pozdedal

  alias Pozdedal.{Catalog, Engine, Settings}
  alias Pozdedal.Engine.CardSetFile
  alias Pozdedal.Play.{Match, Move, Player, Seat}

  resources do
    resource Player do
      define :register_player, action: :register, args: [:token, :nickname]
      define :get_player_by_token_hash, action: :read, get_by: [:token_hash]
      define :create_bot, action: :bot, args: [:nickname]
    end

    resource Match do
      define :open_match, action: :open, args: [:host_id, :card_set_id]
      define :get_match, action: :read, get_by: [:id]
      define :get_match_by_code, action: :read, get_by: [:code]
      define :active_matches, action: :active_for_player, args: [:player_id]
      define :configure_match, action: :configure, args: [:settings]
      define :start_match, action: :start
      define :finish_match, action: :finish
    end

    resource Seat do
      define :join_match, action: :join, args: [:match_id, :player_id]
      define :get_seat, action: :read, get_by: [:match_id, :player_id]
      define :leave_seat, action: :leave
    end

    resource Move do
      define :record_move, action: :record, args: [:match_id, :player_id, :index, :data]
    end
  end

  # -- players ----------------------------------------------------------------

  @doc "The guest holding `token`, if they have picked a nickname."
  @spec player_for_token(String.t() | nil) :: Player.t() | nil
  def player_for_token(nil), do: nil

  def player_for_token(token) do
    case get_player_by_token_hash(Player.hash_token(token)) do
      {:ok, player} -> player
      {:error, _} -> nil
    end
  end

  # -- lobby ------------------------------------------------------------------

  @spec topic(String.t()) :: String.t()
  def topic(match_id), do: "match:#{match_id}"

  def subscribe(match_id), do: Phoenix.PubSub.subscribe(Pozdedal.PubSub, topic(match_id))

  def broadcast(match_id, message),
    do: Phoenix.PubSub.broadcast(Pozdedal.PubSub, topic(match_id), message)

  @doc """
  Opens a match hosted by `player` with the given card set, or with the
  "Original" set (imported from the bundled file if the database has none).
  """
  @spec open(Player.t(), String.t() | nil) :: {:ok, Match.t()} | {:error, term()}
  def open(player, card_set_id \\ nil) do
    with {:ok, set_id} <- card_set_id_or_default(card_set_id) do
      open_match(player.id, set_id)
    end
  end

  defp card_set_id_or_default(nil) do
    case Catalog.get_card_set_by_name("Original") do
      {:ok, set} ->
        {:ok, set.id}

      {:error, _} ->
        case Catalog.list_card_sets!() do
          [set | _] ->
            {:ok, set.id}

          [] ->
            with {:ok, set} <- Catalog.import_file(CardSetFile.original_path()), do: {:ok, set.id}
        end
    end
  end

  defp card_set_id_or_default(id), do: {:ok, id}

  @spec join(Match.t(), Player.t()) :: {:ok, Seat.t()} | {:error, term()}
  def join(match, player) do
    with {:ok, seat} <- join_match(match.id, player.id) do
      broadcast(match.id, :lobby)
      {:ok, seat}
    end
  end

  @spec leave(Match.t(), Player.t()) :: :ok | {:error, term()}
  def leave(match, player) do
    with {:ok, seat} <- get_seat(match.id, player.id),
         :ok <- leave_seat(seat) do
      broadcast(match.id, :lobby)
      :ok
    end
  end

  @doc "Changes the lobby's variant settings (see `Pozdedal.Settings`); only its host may."
  @spec configure(Match.t(), Player.t(), map()) :: {:ok, Match.t()} | {:error, term()}
  def configure(%Match{host_id: host_id} = match, %Player{id: host_id}, params) do
    settings = params |> Settings.parse() |> Settings.to_map()

    with {:ok, match} <- configure_match(match, settings) do
      broadcast(match.id, :lobby)
      {:ok, match}
    end
  end

  def configure(_match, _player, _params), do: {:error, :not_host}

  @doc "Seats a new bot at the lobby; only its host may."
  @spec add_bot(Match.t(), Player.t()) :: {:ok, Seat.t()} | {:error, term()}
  def add_bot(%Match{host_id: host_id} = match, %Player{id: host_id}) do
    match = Ash.load!(match, seats: :player)
    taken = for seat <- match.seats, do: seat.player.nickname
    name = Enum.find(Enum.map(1..4, &"Bot #{&1}"), &(&1 not in taken))

    with {:ok, bot} <- create_bot(name), do: join(match, bot)
  end

  def add_bot(_match, _player), do: {:error, :not_host}

  @doc "Takes a bot's seat away; only the host may."
  @spec remove_bot(Match.t(), Player.t(), String.t()) :: :ok | {:error, term()}
  def remove_bot(%Match{host_id: host_id} = match, %Player{id: host_id}, bot_id) do
    with {:ok, seat} <- get_seat(match.id, bot_id, load: :player),
         true <- seat.player.bot || {:error, :not_a_bot},
         :ok <- leave_seat(seat) do
      broadcast(match.id, :lobby)
      :ok
    end
  end

  def remove_bot(_match, _player, _bot_id), do: {:error, :not_host}

  @doc "Starts the match; only its host may."
  @spec start(Match.t(), Player.t()) :: {:ok, Match.t()} | {:error, term()}
  def start(%Match{host_id: host_id} = match, %Player{id: host_id}) do
    with {:ok, match} <- start_match(match) do
      broadcast(match.id, :lobby)
      {:ok, match}
    end
  end

  def start(_match, _player), do: {:error, :not_host}

  # -- game -------------------------------------------------------------------

  @doc """
  Rebuilds the engine game of a started match from its cards, seed, seats
  and move log (all loaded).
  """
  @spec rebuild(Match.t()) :: {:ok, Engine.Game.t()} | {:error, term()}
  def rebuild(%Match{status: :lobby}), do: {:error, :not_started}

  def rebuild(%Match{} = match) do
    players = Enum.map(match.seats, & &1.player_id)
    settings = Settings.parse(match.settings)
    opts = [seed: match.seed] ++ Settings.game_opts(settings)

    with {:ok, cards} <- engine_cards(match.cards),
         {:ok, game} <- Engine.Game.new(players, cards, opts) do
      Enum.reduce_while(match.moves, {:ok, game}, fn move, {:ok, game} ->
        case Engine.Game.play(game, move.player_id, Move.decode(move.data)) do
          {:ok, game} -> {:cont, {:ok, game}}
          {:error, reason} -> {:halt, {:error, {:bad_move, move.index, reason}}}
        end
      end)
    end
  end

  @doc "A card as stored in a match's `cards`."
  @spec snapshot(Engine.Card.t()) :: map()
  def snapshot(card) do
    {rows, treasures} = Engine.Card.to_rows(card)

    %{
      "id" => to_string(card.id),
      "rows" => rows,
      "treasures" => Enum.map(treasures, &to_string/1)
    }
  end

  defp engine_cards(snapshot) do
    Enum.reduce_while(snapshot, {:ok, []}, fn card, {:ok, acc} ->
      card = Map.new(card, fn {k, v} -> {to_string(k), v} end)

      case Engine.Card.from_rows(card["id"], card["rows"], card["treasures"]) do
        {:ok, c} -> {:cont, {:ok, [c | acc]}}
        {:error, msg} -> {:halt, {:error, {:bad_card, card["id"], msg}}}
      end
    end)
    |> case do
      {:ok, cards} -> {:ok, Enum.reverse(cards)}
      error -> error
    end
  end

  @doc "Nicknames by player id, for a match with `seats: :player` loaded."
  @spec names(Match.t()) :: %{String.t() => String.t()}
  def names(match), do: Map.new(match.seats, &{&1.player_id, &1.player.nickname})
end
