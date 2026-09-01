import dixhuit_mots/browser
import dixhuit_mots/puzzle
import dixhuit_mots/storage.{type ActiveAttempt, ActiveAttempt}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event

const initial_seconds = 30

const normal_lives = 6

const easy_lives_per_word = 3

const correct_feedback_delay = 750

const incorrect_feedback_delay = 400

pub type Completion {
  Completion(
    score: Int,
    points: Int,
    failed_target: Option(String),
    easy_mode: Bool,
  )
}

type AnswerFeedback {
  NoAnswerFeedback
  CorrectAnswer(Int)
  IncorrectAnswer(Int)
}

pub opaque type Model {
  Model(
    date: String,
    rounds: List(puzzle.Round),
    round_index: Int,
    selected_ids: List(Int),
    points: Int,
    easy_mode: Bool,
    remaining_lives: Int,
    shuffle_count: Int,
    seconds_left: Int,
    timer_token: Int,
    answer_feedback: AnswerFeedback,
    feedback: String,
    completion: Option(Completion),
  )
}

pub type Message {
  UserSelectedTile(Int)
  UserTypedAnswer(String)
  UserFocusedAnswerInput
  UserPressedRandomizeButton
  UserRandomizedTiles
  UserClearedSelection
  UserPressedKey(String)
  TimerTicked(Int)
  AnswerFeedbackEnded(Int)
}

pub fn init(
  date: String,
  rounds: List(puzzle.Round),
  saved_attempt: Option(ActiveAttempt),
  easy_mode_preference: Bool,
  timer_token: Int,
) -> #(Model, Effect(Message)) {
  let attempt = resume_attempt(saved_attempt, date, easy_mode_preference)
  let model =
    Model(
      date:,
      rounds:,
      round_index: attempt.round_index,
      selected_ids: [],
      points: attempt.points,
      easy_mode: attempt.easy_mode,
      remaining_lives: attempt.remaining_lives,
      shuffle_count: attempt.shuffle_count,
      seconds_left: attempt.seconds_left,
      timer_token:,
      answer_feedback: NoAnswerFeedback,
      feedback: "",
      completion: None,
    )

  #(
    model,
    effect.batch([schedule_tick(timer_token), save_active_attempt(model)]),
  )
}

fn resume_attempt(
  saved_attempt: Option(ActiveAttempt),
  date: String,
  easy_mode_preference: Bool,
) -> ActiveAttempt {
  case saved_attempt {
    Some(attempt) if attempt.date == date ->
      ActiveAttempt(
        ..attempt,
        seconds_left: int.max(0, attempt.seconds_left - 1),
      )
    _ ->
      ActiveAttempt(
        date:,
        round_index: 0,
        seconds_left: initial_seconds,
        points: 0,
        remaining_lives: lives_for_round(easy_mode_preference),
        shuffle_count: 0,
        easy_mode: easy_mode_preference,
      )
  }
}

pub fn completion(model: Model) -> Option(Completion) {
  model.completion
}

pub fn timer_token(model: Model) -> Int {
  model.timer_token
}

pub fn update(model: Model, message: Message) -> #(Model, Effect(Message)) {
  case message {
    UserSelectedTile(id) -> select_tile(model, id)
    UserTypedAnswer(answer) -> type_answer(model, answer)
    UserFocusedAnswerInput -> #(model, scroll_tiles_into_view())
    UserPressedRandomizeButton -> #(model, effect.none())
    UserRandomizedTiles -> randomize_tiles(model)
    UserClearedSelection -> clear_selection(model)
    UserPressedKey(key) -> handle_key(model, key)
    TimerTicked(token) -> handle_tick(model, token)
    AnswerFeedbackEnded(token) -> finish_answer_feedback(model, token)
  }
}

fn select_tile(model: Model, id: Int) -> #(Model, Effect(Message)) {
  case model.answer_feedback, current_round(model) {
    NoAnswerFeedback, Some(round) ->
      case list.contains(model.selected_ids, id) {
        True ->
          case last_selected_id(model.selected_ids) == Some(id) {
            True -> #(
              Model(
                ..model,
                selected_ids: remove_last(model.selected_ids),
                feedback: "",
              ),
              effect.none(),
            )
            False -> #(
              Model(..model, selected_ids: [], feedback: ""),
              effect.none(),
            )
          }
        False -> {
          let selected_ids = list.append(model.selected_ids, [id])
          let selected = Model(..model, selected_ids:, feedback: "")

          case list.length(selected_ids) == puzzle.tile_count(round) {
            True -> submit_answer(selected, round)
            False -> #(selected, effect.none())
          }
        }
      }
    _, _ -> #(model, effect.none())
  }
}

fn last_selected_id(ids: List(Int)) -> Option(Int) {
  case list.reverse(ids) {
    [] -> None
    [id, ..] -> Some(id)
  }
}

fn clear_selection(model: Model) -> #(Model, Effect(Message)) {
  case model.answer_feedback {
    NoAnswerFeedback -> #(
      Model(..model, selected_ids: [], feedback: ""),
      effect.none(),
    )
    _ -> #(model, effect.none())
  }
}

fn randomize_tiles(model: Model) -> #(Model, Effect(Message)) {
  case model.answer_feedback, model.remaining_lives {
    NoAnswerFeedback, lives if lives > 0 -> {
      let next =
        Model(
          ..model,
          selected_ids: [],
          remaining_lives: lives - 1,
          shuffle_count: model.shuffle_count + 1,
          feedback: "",
        )
      #(next, save_active_attempt(next))
    }
    _, _ -> #(model, effect.none())
  }
}

fn type_answer(model: Model, answer: String) -> #(Model, Effect(Message)) {
  case model.answer_feedback, current_round(model) {
    NoAnswerFeedback, Some(round) ->
      case puzzle.tile_ids_for_answer(round, answer) {
        None -> #(model, effect.none())
        Some(selected_ids) -> {
          let selected = Model(..model, selected_ids:, feedback: "")
          case list.length(selected_ids) == puzzle.tile_count(round) {
            True -> submit_answer(selected, round)
            False -> #(selected, effect.none())
          }
        }
      }
    _, _ -> #(model, effect.none())
  }
}

fn handle_key(model: Model, key: String) -> #(Model, Effect(Message)) {
  case model.answer_feedback {
    NoAnswerFeedback ->
      case key {
        "Space" -> randomize_tiles(model)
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
    _ -> #(model, effect.none())
  }
}

fn submit_answer(
  model: Model,
  round: puzzle.Round,
) -> #(Model, Effect(Message)) {
  case puzzle.is_correct_answer(round, model.selected_ids) {
    False -> show_answer_feedback(model, IncorrectAnswer)
    True ->
      show_answer_feedback(
        Model(
          ..model,
          points: model.points
            + puzzle.points_for_answer(model.easy_mode, model.seconds_left),
        ),
        CorrectAnswer,
      )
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
  case model.answer_feedback {
    CorrectAnswer(active_token) if token == active_token ->
      case model.round_index + 1 == list.length(model.rounds) {
        True ->
          finish_game(
            Model(..model, answer_feedback: NoAnswerFeedback),
            18,
            model.points,
            None,
          )
        False -> {
          let next_token = model.timer_token + 1
          let next =
            Model(
              ..model,
              round_index: model.round_index + 1,
              selected_ids: [],
              shuffle_count: 0,
              remaining_lives: next_round_lives(model),
              seconds_left: initial_seconds,
              timer_token: next_token,
              answer_feedback: NoAnswerFeedback,
              feedback: "Bien joué.",
            )
          #(
            next,
            effect.batch([
              schedule_tick(next_token),
              save_active_attempt(next),
            ]),
          )
        }
      }
    IncorrectAnswer(active_token) if token == active_token -> #(
      Model(
        ..model,
        selected_ids: [],
        answer_feedback: NoAnswerFeedback,
        feedback: "",
      ),
      schedule_tick(model.timer_token),
    )
    _ -> #(model, effect.none())
  }
}

fn handle_tick(model: Model, token: Int) -> #(Model, Effect(Message)) {
  case token == model.timer_token {
    False -> #(model, effect.none())
    True ->
      case model.seconds_left <= 1 {
        True ->
          finish_game(
            model,
            model.round_index,
            model.points,
            failed_target(model),
          )
        False -> {
          let seconds_left = model.seconds_left - 1
          let feedback = case model.easy_mode && seconds_left <= 18 {
            True -> ""
            False -> model.feedback
          }
          let next = Model(..model, seconds_left:, feedback:)
          #(
            next,
            effect.batch([schedule_tick(token), save_active_attempt(next)]),
          )
        }
      }
  }
}

fn lives_for_round(easy_mode: Bool) -> Int {
  case easy_mode {
    True -> easy_lives_per_word
    False -> normal_lives
  }
}

fn next_round_lives(model: Model) -> Int {
  case model.easy_mode {
    True -> easy_lives_per_word
    False -> model.remaining_lives
  }
}

fn finish_game(
  model: Model,
  score: Int,
  points: Int,
  failed_target: Option(String),
) -> #(Model, Effect(Message)) {
  #(
    Model(
      ..model,
      selected_ids: [],
      timer_token: model.timer_token + 1,
      answer_feedback: NoAnswerFeedback,
      feedback: "",
      completion: Some(Completion(
        score:,
        points:,
        failed_target:,
        easy_mode: model.easy_mode,
      )),
    ),
    effect.none(),
  )
}

fn failed_target(model: Model) -> Option(String) {
  case current_round(model) {
    Some(round) -> Some(round.target)
    None -> None
  }
}

fn current_round(model: Model) -> Option(puzzle.Round) {
  case puzzle.round_at(model.rounds, model.round_index) {
    None -> None
    Some(round) ->
      Some(puzzle.shuffled_round(round, model.date, model.shuffle_count))
  }
}

fn remove_last(ids: List(Int)) -> List(Int) {
  case list.reverse(ids) {
    [] -> []
    [_, ..rest] -> list.reverse(rest)
  }
}

pub fn view(model: Model) -> Element(Message) {
  case current_round(model) {
    None ->
      html.section([attribute.class("centered-screen")], [
        html.p([attribute.class("eyebrow")], [html.text("Chargement")]),
        html.h1([], [html.text("Le défi est incomplet.")]),
      ])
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
        view_answer_input(round, model.selected_ids, model.answer_feedback),
        view_easy_hints(model, round),
        view_tile_grid(
          round,
          model.selected_ids,
          model.answer_feedback,
          model.shuffle_count,
        ),
        view_randomize_control(model),
      ])
  }
}

fn view_answer_input(
  round: puzzle.Round,
  selected_ids: List(Int),
  feedback: AnswerFeedback,
) -> Element(Message) {
  html.input([
    attribute.class("answer-input"),
    attribute.classes([
      #("answer-input--correct", is_correct_feedback(feedback)),
      #("answer-input--incorrect", is_incorrect_feedback(feedback)),
    ]),
    attribute.type_("text"),
    attribute.value(displayed_answer(round, selected_ids, feedback)),
    attribute.maxlength(puzzle.tile_count(round)),
    attribute.inputmode("text"),
    attribute.autocapitalize("characters"),
    attribute.autocorrect(False),
    attribute.autocomplete("off"),
    attribute.spellcheck(False),
    attribute.aria_label("Votre réponse"),
    event.on_input(UserTypedAnswer),
    event.on_focus(UserFocusedAnswerInput),
  ])
}

fn view_easy_hints(model: Model, round: puzzle.Round) -> Element(Message) {
  html.p(
    [attribute.class("feedback easy-hint"), attribute.aria_live("polite")],
    [
      html.text(case model.feedback {
        "" ->
          case model.easy_mode {
            True -> easy_hint(round.target, model.seconds_left)
            False -> ""
          }
        feedback -> feedback
      }),
    ],
  )
}

fn easy_hint(target: String, seconds_left: Int) -> String {
  let letters = string.to_graphemes(target)
  case seconds_left <= 9 {
    True -> "Indice : " <> first_letter(letters) <> "…" <> last_letter(letters)
    False ->
      case seconds_left <= 18 {
        True -> "Indice : " <> first_letter(letters) <> "…"
        False -> ""
      }
  }
}

fn first_letter(letters: List(String)) -> String {
  case letters {
    [letter, ..] -> string.uppercase(letter)
    [] -> ""
  }
}

fn last_letter(letters: List(String)) -> String {
  case list.reverse(letters) {
    [letter, ..] -> string.uppercase(letter)
    [] -> ""
  }
}

fn view_randomize_control(model: Model) -> Element(Message) {
  html.div([attribute.class("randomize-control")], [
    html.div([attribute.class("randomize-button")], [
      html.button(
        [
          attribute.class("secondary-action"),
          attribute.type_("button"),
          attribute.disabled(
            model.remaining_lives == 0
            || model.answer_feedback != NoAnswerFeedback,
          ),
          event.prevent_default(event.on_mouse_down(UserPressedRandomizeButton)),
          event.on_click(UserRandomizedTiles),
        ],
        [html.text("Mélanger")],
      ),
      html.p([attribute.class("randomize-shortcut")], [
        html.text("Touche Espace"),
      ]),
    ]),
    html.span([attribute.class("randomize-lives")], [
      html.text(
        int.to_string(model.remaining_lives)
        <> case model.easy_mode {
          True -> " restants pour ce mot"
          False -> " restants aujourd'hui"
        },
      ),
    ]),
  ])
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

fn view_tile_grid(
  round: puzzle.Round,
  selected_ids: List(Int),
  feedback: AnswerFeedback,
  shuffle_count: Int,
) -> Element(Message) {
  html.div(
    [
      attribute.class("tile-grid"),
      attribute.classes([
        #("tile-grid--correct", is_correct_feedback(feedback)),
        #("tile-grid--incorrect", is_incorrect_feedback(feedback)),
        #("tile-grid--shuffled-a", shuffle_count % 2 == 1),
        #("tile-grid--shuffled-b", shuffle_count > 0 && shuffle_count % 2 == 0),
      ]),
      attribute.style("--columns", int.to_string(puzzle.tile_count(round))),
      attribute.role("group"),
      attribute.aria_label("Lettres disponibles"),
    ],
    list.map(round.tiles, fn(tile) {
      let selected = list.contains(selected_ids, tile.id)
      html.button(
        [
          attribute.class("letter-tile"),
          attribute.style("--tile-index", int.to_string(tile.id)),
          attribute.classes([#("letter-tile--selected", selected)]),
          attribute.type_("button"),
          attribute.tabindex(-1),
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

fn save_active_attempt(model: Model) -> Effect(message) {
  use _ <- effect.from
  browser.save_active_attempt(
    storage.encode_active_attempt(ActiveAttempt(
      date: model.date,
      round_index: model.round_index,
      seconds_left: model.seconds_left,
      points: model.points,
      remaining_lives: model.remaining_lives,
      shuffle_count: model.shuffle_count,
      easy_mode: model.easy_mode,
    )),
  )
}

fn schedule_tick(token: Int) -> Effect(Message) {
  use dispatch <- effect.from
  browser.set_timeout(1000, fn() { dispatch(TimerTicked(token)) })
}

fn scroll_tiles_into_view() -> Effect(message) {
  use _ <- effect.from
  browser.scroll_tiles_into_view()
}

fn schedule_answer_feedback_end(token: Int, delay: Int) -> Effect(Message) {
  use dispatch <- effect.from
  browser.set_timeout(delay, fn() { dispatch(AnswerFeedbackEnded(token)) })
}
