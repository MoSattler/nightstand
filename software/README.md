# Software

The player as a Mac app that shows the whole box. It will move into the real one, onto its Raspberry
Pi.

## The knob

| | In a menu | While playing |
|---|---|---|
| **Turn** | moves through the list | changes the volume |
| **Push** | opens | pauses and plays |
| **Hold** | goes back | opens the menu |
| **Push and turn** | moves through the list | skips half a minute, or a song |

On the Mac, click the knob or drag around it. The scroll wheel and the arrow keys turn it, Space
pushes it (hold it to hold), Esc goes back, and Shift is pushing while turning. Drag the box to move
it, and right-click it for the servers.

After 30 seconds the display dims, or becomes a clock when nothing plays. With a sleep timer it goes
dark, and the first touch only lights it.

## Run it

```sh
make open   # with your servers
make demo   # with a made-up library
```

Each server needs its address and an API key, which its web page makes (Audiobookshelf 2.26 or later,
Navidrome 0.65 or later). The keys are kept in the keychain.

## Layout

- `Sources/PlayerCore/`: the player without its box: the display's dots, the menus (`Deck`), the
  screens and the two servers. It uses Foundation only, so it can run on the Pi.
- `Sources/Nightstand/`: the box on a Mac: the front, the knob, the sound and the sign-in.

## Test it

`make test` needs nothing. To test the server code too, set `ABS_ADDRESS` and `ABS_KEY`, or
`NAVIDROME_ADDRESS` and `NAVIDROME_KEY`. Use servers for testing: the tests change your place in books
and count plays.

To drive the app from a script, start it with `--remote` and write lines such as `turn 1`, `push`,
`hold`, `skip 1` or `shot front.png` to its input. `--demo --mute` needs neither servers nor speakers.
