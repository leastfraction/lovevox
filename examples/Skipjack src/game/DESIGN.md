# From the airfield to the radio trawler

A pilot has one more bomb, an enemy ahead, and just enough fuel to get
home. The radar says another enemy is closing from behind. That moment
was the starting point for *Skipjack*.

## What the DOS games taught me

David L. Clark's *Sopwith* began at BMB Compuscience in Milton, Ontario,
as a demonstration of the Imaginet network. The original documentation
dated April 24, 1984 describes both a solo training flight and a game
against computer pilots. Network play could accommodate four players.
Those are useful clues to how much of the game worked before there was
anyone to dogfight. A small aircraft, a few vulnerable buildings and the
challenge of lining up an approach already made a game.

The manual treats destroying all targets and accumulating points as
separate goals. It gives about a tenth of the screen to instruments and
a picture of the whole world. The H key sends a pilot home to replenish
fuel, bombs and rounds. The same document candidly warns that the
computer pilot can crash on the way home.

The two familiar DOS versions have different visual characters. The
1984 solid white ground later gave way to a contour. A later manual
covers escalating difficulty, joystick operation and the odd consequences
of shooting wildlife. The version often called *Sopwith 2* added birds,
oxen and dangerous persistent debris. Later editions changed the rules
again, including novice flight and damage. I drew on different parts of those editions
when deciding what would work at sea.

## Decisions for this game

* **A readable strip of country.** The default view uses three depths of
  landscape, a hard waterline and a thin reef profile. The F4 display
  strips scenery back to two contours and four inks at the game's own
  480 by 270 resolution. The sea occupies half the combat space.
* **A moving aim point.** The flying fish keeps moving and pitches into
  a dive. A charge inherits forward velocity. Its vertical acceleration
  reverses below the sea. The two-sided problem replaces the runway,
  stall and inverted-flight learning curve.
* **A reason to turn back.** Spare fish, hull points, fuel, ammunition
  and charges make one more pass a decision. Recall steers home by the
  shorter route and leaves the fish vulnerable. The stage preserves
  converted stations through a crash.
* **A world that plays along.** A flipped transmitter joins the score.
  Dive to close the low-pass filter. Cross on a beat to replenish
  ammunition. The soundtrack doubles as a timing cue. Records lure the
  player down against the reef, and the sonically busiest moments often
  arrive just as the hull is failing.
* **A score chase.** The whole campaign fits a short session. The dial
  offers repeatable variations. A harder encore, disc collection, no-hit
  attempts and high scores reward repeated flights.

The result is a single-player game. Its code, lettering, aircraft,
characters, seascapes, animation and score were built for this project.
It contains no original DOS game data, artwork, music or port source.

## Reading and visual references

1. [BMB's April 1984 documentation](https://fragglet.github.io/sdl-sopwith/original-files/sopwith1_docs.txt) covers victory, controls, resupply, screen layout and the homeward pilot.
2. [The later DOS manual](https://fragglet.github.io/sdl-sopwith/original-files/sopwith2_docs.txt) covers the progression system, expanded radar, scoring and controls.
3. [BMB and Imaginet](https://fragglet.github.io/sdl-sopwith/history2.html) gives the Canadian network and trade-show background.
4. [A comparison of DOS versions](https://fragglet.github.io/sdl-sopwith/history4.html) documents the ground, speed, wildlife, multiplayer and later design changes.
5. The preserved [early scene](https://fragglet.github.io/sdl-sopwith/original-files/sopwith1_001.png) and [later scene](https://fragglet.github.io/sdl-sopwith/original-files/sopwith2_001.png) show the change in terrain treatment and the scale of the aircraft.
6. [lovevox, revision d5f0ebd](https://github.com/leastfraction/lovevox/tree/d5f0ebd2deb3d0050918e6ef39ff740f7c70911f) documents the bindings and the clock, scale, rhythm and random-stream helpers.
7. [SunVox manual](https://warmplace.ru/soft/sunvox/manual.php) documents generator waveforms, the Kicker, tracker delays and tempo effects.
