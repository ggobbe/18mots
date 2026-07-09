import dixhuit_mots/puzzle
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import lustre
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event

const initial_seconds = 30

const correct_feedback_delay = 750

const incorrect_feedback_delay = 400

type Screen {
  Loading
  Welcome
  Playing
  Results
  Archive
  LoadError
}

type StoredResult {
  StoredResult(
    date: String,
    score: Int,
    status: String,
    failed_target: Option(String),
  )
}

type AnswerFeedback {
  NoAnswerFeedback
  CorrectAnswer(Int)
  IncorrectAnswer(Int)
}

type Model {
  Model(
    screen: Screen,
    today: String,
    date: String,
    archive_date: String,
    word_bank: Option(puzzle.WordBank),
    rounds: List(puzzle.Round),
    round_index: Int,
    selected_ids: List(Int),
    seconds_left: Int,
    timer_token: Int,
    results: List(StoredResult),
    last_result: Option(StoredResult),
    answer_feedback: AnswerFeedback,
    feedback: String,
    load_error: String,
  )
}

type Message {
  WordBankLoaded(Result(String, String))
  StorageLoaded(Result(String, String))
  UserStartedToday
  UserOpenedArchive
  UserOpenedWelcome
  UserChangedArchiveDate(String)
  UserStartedArchive
  UserSelectedTile(Int)
  UserClearedSelection
  UserPressedKey(String)
  TimerTicked(Int)
  AnswerFeedbackEnded(Int)
  RetryLoading
}

pub fn main() {
  let today = today_in_paris()
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", initial_model(today))

  Nil
}

fn initial_model(today: String) -> Model {
  Model(
    screen: Loading,
    today:,
    date: today,
    archive_date: today,
    word_bank: None,
    rounds: [],
    round_index: 0,
    selected_ids: [],
    seconds_left: initial_seconds,
    timer_token: 0,
    results: [],
    last_result: None,
    answer_feedback: NoAnswerFeedback,
    feedback: "",
    load_error: "",
  )
}

fn init(model: Model) -> #(Model, Effect(Message)) {
  #(model, effect.batch([load_word_bank(), load_results()]))
}

fn update(model: Model, message: Message) -> #(Model, Effect(Message)) {
  case message {
    WordBankLoaded(Ok(contents)) ->
      case puzzle.parse_word_bank(contents) {
        Ok(bank) -> #(
          Model(..model, screen: Welcome, word_bank: Some(bank)),
          effect.none(),
        )
        Error(reason) -> #(
          Model(..model, screen: LoadError, load_error: reason),
          effect.none(),
        )
      }

    WordBankLoaded(Error(reason)) -> #(
      Model(
        ..model,
        screen: LoadError,
        load_error: "Impossible de charger les mots : " <> reason,
      ),
      effect.none(),
    )

    StorageLoaded(Ok(serialized)) ->
      case json.parse(serialized, stored_results_decoder()) {
        Ok(results) -> #(Model(..model, results:), effect.none())
        Error(_) -> #(model, effect.none())
      }

    StorageLoaded(Error(_)) -> #(model, effect.none())
    UserStartedToday -> start_game(model, model.today)
    UserOpenedArchive -> #(
      Model(..model, screen: Archive, feedback: ""),
      effect.none(),
    )
    UserOpenedWelcome -> #(
      Model(..model, screen: Welcome, feedback: ""),
      effect.none(),
    )
    UserChangedArchiveDate(date) -> #(
      Model(..model, archive_date: date, feedback: ""),
      effect.none(),
    )
    UserStartedArchive -> start_game(model, model.archive_date)
    UserSelectedTile(id) -> select_tile(model, id)
    UserClearedSelection -> clear_selection(model)
    UserPressedKey(key) -> handle_key(model, key)
    TimerTicked(token) -> handle_tick(model, token)
    AnswerFeedbackEnded(token) -> finish_answer_feedback(model, token)
    RetryLoading -> #(
      Model(..model, screen: Loading, load_error: ""),
      load_word_bank(),
    )
  }
}

fn start_game(model: Model, date: String) -> #(Model, Effect(Message)) {
  case puzzle.is_available_date(date, model.today) {
    False -> #(
      Model(
        ..model,
        feedback: "Choisissez une date entre le "
          <> puzzle.release_date
          <> " et aujourd'hui.",
      ),
      effect.none(),
    )
    True ->
      case find_result(model.results, date) {
        Some(result) -> #(
          Model(
            ..model,
            screen: Results,
            date:,
            last_result: Some(result),
            feedback: "",
          ),
          effect.none(),
        )
        None ->
          case model.word_bank {
            None -> #(Model(..model, screen: Loading), load_word_bank())
            Some(bank) ->
              case puzzle.generate(bank, date, model.today) {
                Error(reason) -> #(
                  Model(..model, screen: LoadError, load_error: reason),
                  effect.none(),
                )
                Ok(rounds) -> {
                  let token = model.timer_token + 1
                  let next =
                    Model(
                      ..model,
                      screen: Playing,
                      date: date,
                      rounds:,
                      round_index: 0,
                      selected_ids: [],
                      seconds_left: initial_seconds,
                      timer_token: token,
                      last_result: None,
                      answer_feedback: NoAnswerFeedback,
                      feedback: "",
                    )
                  #(next, schedule_tick(token))
                }
              }
          }
      }
  }
}

fn select_tile(model: Model, id: Int) -> #(Model, Effect(Message)) {
  case model.screen, model.answer_feedback, current_round(model) {
    Playing, NoAnswerFeedback, Some(round) ->
      case list.contains(model.selected_ids, id) {
        True -> #(model, effect.none())
        False -> {
          let selected_ids = list.append(model.selected_ids, [id])
          let selected = Model(..model, selected_ids:, feedback: "")

          case list.length(selected_ids) == puzzle.tile_count(round) {
            True -> submit_answer(selected, round)
            False -> #(selected, effect.none())
          }
        }
      }
    _, _, _ -> #(model, effect.none())
  }
}

fn clear_selection(model: Model) -> #(Model, Effect(Message)) {
  case model.screen, model.answer_feedback {
    Playing, NoAnswerFeedback -> #(
      Model(..model, selected_ids: [], feedback: ""),
      effect.none(),
    )
    _, _ -> #(model, effect.none())
  }
}

fn handle_key(model: Model, key: String) -> #(Model, Effect(Message)) {
  case model.screen, model.answer_feedback {
    Playing, NoAnswerFeedback ->
      case key {
        "Backspace" -> #(
          Model(
            ..model,
            selected_ids: remove_last(model.selected_ids),
            feedback: "",
          ),
          effect.none(),
        )
        _ ->
          case current_round(model) {
            None -> #(model, effect.none())
            Some(round) ->
              case
                puzzle.first_matching_unused_tile(
                  round,
                  model.selected_ids,
                  key,
                )
              {
                None -> #(model, effect.none())
                Some(id) -> select_tile(model, id)
              }
          }
      }
    _, _ -> #(model, effect.none())
  }
}

fn submit_answer(
  model: Model,
  round: puzzle.Round,
) -> #(Model, Effect(Message)) {
  case puzzle.is_correct_answer(round, model.selected_ids) {
    False -> show_answer_feedback(model, IncorrectAnswer)
    True -> show_answer_feedback(model, CorrectAnswer)
  }
}

fn show_answer_feedback(
  model: Model,
  feedback: fn(Int) -> AnswerFeedback,
) -> #(Model, Effect(Message)) {
  let token = model.timer_token + 1
  let answer_feedback = feedback(token)
  let delay = case answer_feedback {
    CorrectAnswer(_) -> correct_feedback_delay
    IncorrectAnswer(_) -> incorrect_feedback_delay
    NoAnswerFeedback -> 0
  }

  #(
    Model(..model, timer_token: token, answer_feedback:),
    schedule_answer_feedback_end(token, delay),
  )
}

fn finish_answer_feedback(
  model: Model,
  token: Int,
) -> #(Model, Effect(Message)) {
  case model.screen, model.answer_feedback {
    Playing, CorrectAnswer(active_token) if token == active_token ->
      case model.round_index + 1 == list.length(model.rounds) {
        True ->
          finish_game(
            Model(..model, answer_feedback: NoAnswerFeedback),
            18,
            "terminé",
            None,
          )
        False -> {
          let next_token = model.timer_token + 1
          let next =
            Model(
              ..model,
              round_index: model.round_index + 1,
              selected_ids: [],
              seconds_left: initial_seconds,
              timer_token: next_token,
              answer_feedback: NoAnswerFeedback,
              feedback: "Bien joué.",
            )
          #(next, schedule_tick(next_token))
        }
      }
    Playing, IncorrectAnswer(active_token) if token == active_token -> #(
      Model(
        ..model,
        selected_ids: [],
        answer_feedback: NoAnswerFeedback,
        feedback: "Ce n'est pas le mot attendu.",
      ),
      schedule_tick(model.timer_token),
    )
    _, _ -> #(model, effect.none())
  }
}

fn handle_tick(model: Model, token: Int) -> #(Model, Effect(Message)) {
  case model.screen == Playing && token == model.timer_token {
    False -> #(model, effect.none())
    True ->
      case model.seconds_left <= 1 {
        True ->
          finish_game(
            model,
            model.round_index,
            "temps écoulé",
            failed_target(model),
          )
        False -> {
          let next = Model(..model, seconds_left: model.seconds_left - 1)
          #(next, schedule_tick(token))
        }
      }
  }
}

fn finish_game(
  model: Model,
  score: Int,
  status: String,
  failed_target: Option(String),
) -> #(Model, Effect(Message)) {
  let result = StoredResult(date: model.date, score:, status:, failed_target:)
  let results = upsert_result(model.results, result)
  let next =
    Model(
      ..model,
      screen: Results,
      selected_ids: [],
      timer_token: model.timer_token + 1,
      results:,
      last_result: Some(result),
      answer_feedback: NoAnswerFeedback,
      feedback: "",
    )

  #(next, save_results(results))
}

fn failed_target(model: Model) -> Option(String) {
  case current_round(model) {
    Some(round) -> Some(round.target)
    None -> None
  }
}

fn current_round(model: Model) -> Option(puzzle.Round) {
  puzzle.round_at(model.rounds, model.round_index)
}

fn find_result(
  results: List(StoredResult),
  date: String,
) -> Option(StoredResult) {
  case results {
    [] -> None
    [result, ..rest] ->
      case result.date == date {
        True -> Some(result)
        False -> find_result(rest, date)
      }
  }
}

fn upsert_result(
  results: List(StoredResult),
  replacement: StoredResult,
) -> List(StoredResult) {
  case results {
    [] -> [replacement]
    [result, ..rest] ->
      case result.date == replacement.date {
        True -> [replacement, ..rest]
        False -> [result, ..upsert_result(rest, replacement)]
      }
  }
}

fn remove_last(ids: List(Int)) -> List(Int) {
  case list.reverse(ids) {
    [] -> []
    [_, ..rest] -> list.reverse(rest)
  }
}

fn view(model: Model) -> Element(Message) {
  html.main(
    [
      attribute.class("app-shell"),
      attribute.tabindex(0),
      attribute.aria_label("18 Mots"),
      event.on_keydown(UserPressedKey),
    ],
    [
      html.header([attribute.class("app-header")], [
        html.button(
          [
            attribute.class("wordmark"),
            attribute.type_("button"),
            event.on_click(UserOpenedWelcome),
          ],
          [html.text("18 Mots")],
        ),
        html.p([attribute.class("header-date")], [html.text(model.today)]),
      ]),
      view_screen(model),
    ],
  )
}

fn view_screen(model: Model) -> Element(Message) {
  case model.screen {
    Loading -> view_loading()
    Welcome -> view_welcome(model)
    Playing -> view_game(model)
    Results -> view_results(model)
    Archive -> view_archive(model)
    LoadError -> view_load_error(model)
  }
}

fn view_loading() -> Element(Message) {
  html.section([attribute.class("centered-screen")], [
    html.div([attribute.class("loading-mark")], [html.text("18")]),
    html.p([attribute.class("muted")], [html.text("Préparation des mots…")]),
  ])
}

fn view_welcome(model: Model) -> Element(Message) {
  let played_today = find_result(model.results, model.today)

  html.section([attribute.class("welcome-screen")], [
    html.div([attribute.class("welcome-number")], [html.text("18")]),
    html.p([attribute.class("eyebrow")], [html.text("Défi quotidien")]),
    html.h1([], [html.text("Remettez les lettres dans l'ordre.")]),
    html.p([attribute.class("welcome-copy")], [
      html.text("Trois mots de chaque longueur. Trente secondes par mot."),
    ]),
    case played_today {
      None ->
        html.button(
          [
            attribute.class("primary-action"),
            attribute.type_("button"),
            event.on_click(UserStartedToday),
          ],
          [html.text("Jouer aujourd'hui")],
        )
      Some(result) ->
        html.div([attribute.class("played-today")], [
          html.p([], [
            html.text(
              "Défi du jour terminé : " <> int.to_string(result.score) <> "/18",
            ),
          ]),
          html.button(
            [
              attribute.class("secondary-action"),
              attribute.type_("button"),
              event.on_click(UserStartedToday),
            ],
            [html.text("Voir le résultat")],
          ),
        ])
    },
    html.button(
      [
        attribute.class("text-action"),
        attribute.type_("button"),
        event.on_click(UserOpenedArchive),
      ],
      [html.text("Choisir une date")],
    ),
    view_stats(model.results),
  ])
}

fn view_game(model: Model) -> Element(Message) {
  case current_round(model) {
    None ->
      view_load_error(Model(..model, load_error: "Le défi est incomplet."))
    Some(round) ->
      html.section([attribute.class("game-screen")], [
        html.div([attribute.class("game-meta")], [
          html.p([attribute.class("round-count")], [
            html.text("Mot " <> int.to_string(round.number) <> " / 18"),
          ]),
          html.p(
            [
              attribute.classes([
                #("timer", True),
                #("timer--urgent", model.seconds_left <= 8),
              ]),
            ],
            [html.text(int.to_string(model.seconds_left) <> " s")],
          ),
        ]),
        view_answer_slots(round, model.selected_ids, model.answer_feedback),
        html.p([attribute.class("feedback"), attribute.aria_live("polite")], [
          html.text(model.feedback),
        ]),
        view_tile_grid(round, model.selected_ids),
        html.p([attribute.class("game-hint")], [
          html.text("Cliquez le mot assemblé pour effacer votre sélection."),
        ]),
      ])
  }
}

fn view_answer_slots(
  round: puzzle.Round,
  selected_ids: List(Int),
  feedback: AnswerFeedback,
) -> Element(Message) {
  let letters =
    displayed_answer(round, selected_ids, feedback)
    |> string.to_graphemes

  html.button(
    [
      attribute.class("answer-assembly"),
      attribute.classes([
        #("answer-assembly--correct", is_correct_feedback(feedback)),
        #("answer-assembly--incorrect", is_incorrect_feedback(feedback)),
      ]),
      attribute.type_("button"),
      attribute.aria_label("Effacer les lettres sélectionnées"),
      event.on_click(UserClearedSelection),
    ],
    answer_slots(puzzle.tile_count(round), letters),
  )
}

fn displayed_answer(
  round: puzzle.Round,
  selected_ids: List(Int),
  feedback: AnswerFeedback,
) -> String {
  case feedback {
    CorrectAnswer(_) -> round.target
    _ -> puzzle.selected_answer(round, selected_ids)
  }
}

fn is_correct_feedback(feedback: AnswerFeedback) -> Bool {
  case feedback {
    CorrectAnswer(_) -> True
    _ -> False
  }
}

fn is_incorrect_feedback(feedback: AnswerFeedback) -> Bool {
  case feedback {
    IncorrectAnswer(_) -> True
    _ -> False
  }
}

fn answer_slots(
  remaining: Int,
  letters: List(String),
) -> List(Element(Message)) {
  case remaining {
    0 -> []
    _ ->
      case letters {
        [] -> [
          html.span([attribute.class("answer-slot answer-slot--empty")], [
            html.text(" "),
          ]),
          ..answer_slots(remaining - 1, [])
        ]
        [letter, ..rest] -> [
          html.span([attribute.class("answer-slot")], [
            html.text(string.uppercase(letter)),
          ]),
          ..answer_slots(remaining - 1, rest)
        ]
      }
  }
}

fn view_tile_grid(
  round: puzzle.Round,
  selected_ids: List(Int),
) -> Element(Message) {
  html.div(
    [
      attribute.class("tile-grid"),
      attribute.style("--columns", int.to_string(puzzle.columns(round))),
      attribute.role("group"),
      attribute.aria_label("Lettres disponibles"),
    ],
    list.map(round.tiles, fn(tile) {
      let selected = list.contains(selected_ids, tile.id)
      html.button(
        [
          attribute.class("letter-tile"),
          attribute.classes([#("letter-tile--selected", selected)]),
          attribute.type_("button"),
          attribute.aria_pressed(case selected {
            True -> "true"
            False -> "false"
          }),
          attribute.aria_label("Lettre " <> string.uppercase(tile.letter)),
          event.on_click(UserSelectedTile(tile.id)),
        ],
        [html.text(string.uppercase(tile.letter))],
      )
    }),
  )
}

fn view_results(model: Model) -> Element(Message) {
  case model.last_result {
    None -> view_welcome(Model(..model, screen: Welcome))
    Some(result) ->
      html.section([attribute.class("result-screen")], [
        html.p([attribute.class("eyebrow")], [html.text(result.date)]),
        html.div([attribute.class("result-score")], [
          html.strong([], [html.text(int.to_string(result.score))]),
          html.span([], [html.text("/18")]),
        ]),
        html.h1([], [html.text(result_heading(result))]),
        html.p([attribute.class("result-copy")], [
          html.text(result_copy(result)),
        ]),
        view_failed_target(result),
        html.div([attribute.class("result-actions")], [
          html.button(
            [
              attribute.class("primary-action"),
              attribute.type_("button"),
              event.on_click(UserOpenedWelcome),
            ],
            [html.text("Retour au défi")],
          ),
          html.button(
            [
              attribute.class("secondary-action"),
              attribute.type_("button"),
              event.on_click(UserOpenedArchive),
            ],
            [html.text("Archives")],
          ),
        ]),
        view_stats(model.results),
      ])
  }
}

fn view_failed_target(result: StoredResult) -> Element(Message) {
  case result.failed_target {
    None -> html.text("")
    Some(target) ->
      html.p([attribute.class("result-target")], [
        html.text("Le mot était : "),
        html.span([attribute.class("result-target-word")], [
          html.text(string.uppercase(target)),
        ]),
      ])
  }
}

fn view_archive(model: Model) -> Element(Message) {
  html.section([attribute.class("archive-screen")], [
    html.p([attribute.class("eyebrow")], [html.text("Archives")]),
    html.h1([], [html.text("Rejouer un défi passé")]),
    html.p([attribute.class("archive-copy")], [
      html.text(
        "Chaque date garde la même séquence. Un résultat local bloque les nouvelles tentatives.",
      ),
    ]),
    html.div([attribute.class("date-control")], [
      html.input([
        attribute.type_("date"),
        attribute.value(model.archive_date),
        attribute.min(puzzle.release_date),
        attribute.max(model.today),
        attribute.aria_label("Date du défi"),
        event.on_input(UserChangedArchiveDate),
      ]),
      html.button(
        [
          attribute.class("primary-action"),
          attribute.type_("button"),
          event.on_click(UserStartedArchive),
        ],
        [html.text("Ouvrir le défi")],
      ),
    ]),
    html.p([attribute.class("feedback"), attribute.aria_live("polite")], [
      html.text(model.feedback),
    ]),
    html.button(
      [
        attribute.class("text-action"),
        attribute.type_("button"),
        event.on_click(UserOpenedWelcome),
      ],
      [html.text("Retour")],
    ),
  ])
}

fn view_load_error(model: Model) -> Element(Message) {
  html.section([attribute.class("centered-screen")], [
    html.p([attribute.class("eyebrow")], [html.text("Chargement")]),
    html.h1([], [html.text("Les mots ne sont pas disponibles.")]),
    html.p([attribute.class("muted")], [html.text(model.load_error)]),
    html.button(
      [
        attribute.class("primary-action"),
        attribute.type_("button"),
        event.on_click(RetryLoading),
      ],
      [html.text("Réessayer")],
    ),
  ])
}

fn view_stats(results: List(StoredResult)) -> Element(Message) {
  let total = list.length(results)
  let solved = list.fold(results, 0, fn(total, result) { total + result.score })

  html.div([attribute.class("stats-line")], [
    html.span([], [html.text(int.to_string(total) <> " défi(s) joué(s)")]),
    html.span([], [html.text(int.to_string(solved) <> " mots trouvés")]),
  ])
}

fn result_heading(result: StoredResult) -> String {
  case result.status == "terminé" {
    True -> "Défi terminé."
    False -> "Temps écoulé."
  }
}

fn result_copy(result: StoredResult) -> String {
  case result.status == "terminé" {
    True -> "Vous avez survécu aux dix-huit mots."
    False ->
      "Vous avez résolu "
      <> int.to_string(result.score)
      <> " mot(s) avant la fin du temps."
  }
}

fn stored_results_decoder() -> decode.Decoder(List(StoredResult)) {
  use results <- decode.field("results", decode.list(stored_result_decoder()))
  decode.success(results)
}

fn stored_result_decoder() -> decode.Decoder(StoredResult) {
  use date <- decode.field("date", decode.string)
  use score <- decode.field("score", decode.int)
  use status <- decode.field("status", decode.string)
  use failed_target <- decode.optional_field(
    "failed_target",
    None,
    decode.optional(decode.string),
  )
  decode.success(StoredResult(date:, score:, status:, failed_target:))
}

fn encode_results(results: List(StoredResult)) -> String {
  json.object([
    #("schema_version", json.int(1)),
    #("results", json.array(results, encode_result)),
  ])
  |> json.to_string
}

fn encode_result(result: StoredResult) -> json.Json {
  json.object([
    #("date", json.string(result.date)),
    #("score", json.int(result.score)),
    #("status", json.string(result.status)),
    #("failed_target", encode_optional_string(result.failed_target)),
  ])
}

fn encode_optional_string(value: Option(String)) -> json.Json {
  case value {
    None -> json.null()
    Some(string) -> json.string(string)
  }
}

fn load_word_bank() -> Effect(Message) {
  use dispatch <- effect.from
  do_load_word_bank(fn(result) { dispatch(WordBankLoaded(result)) })
}

fn load_results() -> Effect(Message) {
  use dispatch <- effect.from
  do_load_results(fn(result) { dispatch(StorageLoaded(result)) })
}

fn save_results(results: List(StoredResult)) -> Effect(message) {
  use _ <- effect.from
  do_save_results(encode_results(results))
}

fn schedule_tick(token: Int) -> Effect(Message) {
  use dispatch <- effect.from
  do_set_timeout(1000, fn() { dispatch(TimerTicked(token)) })
}

fn schedule_answer_feedback_end(token: Int, delay: Int) -> Effect(Message) {
  use dispatch <- effect.from
  do_set_timeout(delay, fn() { dispatch(AnswerFeedbackEnded(token)) })
}

@external(javascript, "./dixhuit_mots.ffi.mjs", "today_in_paris")
fn today_in_paris() -> String {
  puzzle.release_date
}

@external(javascript, "./dixhuit_mots.ffi.mjs", "load_word_bank")
fn do_load_word_bank(_callback: fn(Result(String, String)) -> Nil) -> Nil {
  Nil
}

@external(javascript, "./dixhuit_mots.ffi.mjs", "load_results")
fn do_load_results(_callback: fn(Result(String, String)) -> Nil) -> Nil {
  Nil
}

@external(javascript, "./dixhuit_mots.ffi.mjs", "save_results")
fn do_save_results(_serialized: String) -> Nil {
  Nil
}

@external(javascript, "./dixhuit_mots.ffi.mjs", "set_timeout")
fn do_set_timeout(_delay: Int, _callback: fn() -> Nil) -> Nil {
  Nil
}
