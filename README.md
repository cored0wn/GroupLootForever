# Group Loot Forever

<p align="center"><img src="Media/logo-256.png" width="200" alt="Group Loot Forever logo"></p>

A [WoW Forever](https://www.wowhead.com/forever) addon for group loot rolls. It counts
who picked Need, Greed or Pass, and who has not picked yet. Hover for the names, in
class colours, each with its level.

On the game's own roll frame, each button gets a number in its corner and its tooltip
gets the names. The pending count, in gold, sits left of the Need and Greed buttons
(hover it for the names):

```
┌──────────────────────────────────────────┐
│ [icon] Electrocutioner Leg  2 [Need]² [Greed]¹ [Pass]¹ │
└──────────────────────────────────────────┘
          hover Need:  Need
                       Thrall (34)
```

The game closes that frame once you pick, and the counts go with it.

Disenchant and Transmog get a count too, once someone picks them. It all works in combat.

## Install

Get it from [CurseForge](https://www.curseforge.com/wow/addons/grouplootforever), or copy the `GroupLootForever` folder to
`World of Warcraft\_forever_\Interface\AddOns\GroupLootForever`, then log in or `/reload`.

### WoW 3.3.5a (Wrath of the Lich King, private servers)

The same addon is written to run on a 3.3.5a client too, for example on a TrinityCore server
(checked against the client's own files and a test, not played in game yet): copy the
`GroupLootForever` folder from the `GroupLootForever-<version>-wotlk.zip` of the
[release](https://github.com/RafaelHGOliveira/GroupLootForever/releases) to
`World of Warcraft\Interface\AddOns`, then log in. It reads the same chat
lines (the client builds them from its own strings, in its own language) and puts the same
numbers on the game's roll frame, with Disenchant but without Transmog and without the
loot history. The server announces automatic passes before it starts the roll; those
count too.

## Commands

| Command | |
|---|---|
| `/glf test` | a made-up roll for 30 seconds, on a copy of the game's roll frame; click a button and it closes, as after a real pick |
| `/glf debug` | turn the debug log on or off |

## How it knows

Each pick is read from the loot lines in chat ("Thrall has selected Need for: ..."), in
the game's own wording, so other languages work too. Who can roll is the group, online,
when the roll starts. The game's loot history, when it lists the players of a drop,
replaces that list and adds Transmog.

Someone out of range gets no roll. Unless the loot history says otherwise, they show as
pending until the roll ends.

## Debug log

Tick it with `/glf debug`, roll for something and `/reload`. The log is in
`WTF\Account\<account>\SavedVariables\GroupLootForever.lua`.

## License

MIT. See [LICENSE](LICENSE).
