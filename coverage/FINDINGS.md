# AdventureBreaker durable findings

_Generated 2026-12-28T02:44:10Z · 132 finding(s)_

## AB-047 [CRITICAL] Planetfall prod: session fully resets (moves/inventory/time revert to near-initial) after ~14 consecutive wait/idle commands  · _open_

- game `planetfall` · area `MECH:consecutive-wait-session-reset` · category `other` · target_sha `unknown`
- command: `new --game planetfall --target prod; then quiet wait x14 (any idle command repeated)`

Black-box against Planetfall prod (6kvs9n5pj4...): sending consecutive wait-type (idle, no state-changing) commands to a session causes the server to silently and completely reset that session's authoritative state back to near-initial values -- moves reverts to 0, time= drops back close to its session-start value, and any acquired ambient item (the ship's 'brochure', normally picked up automatically a few turns in) disappears from inv=. The response is still HTTP 200 with plausible flavor text ('Time passes...'), so nothing signals to a client/player that a reset occurred. Reproduced deterministically 3 times on independent fresh sessions: (1) 300x identical 'wait' (quiet/noGeneratedResponses) -> resets at request #14, 28, 42, 56 ... 294, i.e. every single multiple of 14 with zero exceptions across 21 cycles; (2) 60x alternating 'wait'/'z' (different literal text, same in-fiction effect) -> resets again at exactly 14, 28, 42, 56, ruling out a naive identical-text dedup/idempotency-key explanation; (3) 24x 'wait' with a forced 4-second gap between every call -> reset still lands at exactly request #14 (72s elapsed, vs ~15-20s elapsed to reach #14 in the unpaced tests), ruling out a simple wall-clock TTL/cache-expiry explanation -- the trigger is the COUNT of consecutive idle commands, not elapsed time. Contrast case: sessions replaying the real walkthrough (movement, taking items, puzzle actions, with only short wait streaks of <=10 interspersed with substantive actions) reached move ~150+ cleanly with no reset anywhere near move 14, so this is not simply 'every Nth HTTP request to any session' -- it specifically implicates long streaks of consecutive wait/no-op commands. This directly collides with legitimate gameplay: Planetfall's own walkthrough requires riding the Alfie/Betty shuttle to reach the Lawanda Complex, which is a scripted sequence of ~20 consecutive 'wait' commands (spine steps ~179-200 in adventurebreaker/spine/planetfall.json) with no opportunity to interleave other actions without breaking the shuttle sequence. Every attempt this session to spine-run through that exact stretch reset back to Deck Nine (score 0, starting inventory) partway through the wait run, consistent with this bug being the root cause of that navigation failure.

## AB-007 [HIGH] god mode (LoadAllItems/LoadAllLocations) rebuilds the repository without Init(), returning empty containers and discarding live state  · _open_

- game `planetfall` · area `MECH:god-mode` · category `puzzle-step` · target_sha `c31e9ec`
- command: `god mode take cardboard box -> empty box`

Repository.LoadAllItems and LoadAllLocations do '_allItems = new Dictionary<...>()' then create each instance via Activator.CreateInstance WITHOUT calling Init(). god mode Take/Go call these, so: (1) items come back missing their Init() state - 'god mode take cardboard box' yields an EMPTY box on a fresh prod run, though CardboardBox.Init StartWithItemInside GoodBedistor + K/BSeriesMegafuse + CrackedFromitzBoard; (2) replacing the dict discards the restored state of all other items/locations, scrambling an in-progress session. This also caused the false-alarm 'bedistor noun collision' (god mode's Repository.GetItem lacks the precise-matching/disambiguation the real SimpleInteractionEngine parser uses, so it grabbed the fused bedistor). Blocks god-mode-based testing of any Init-dependent item/container. Fix: call Init() on created instances and/or only add missing types instead of replacing the dict (mirror GetLocation<T> which Init()s on creation). Verified in origin/main c31e9ec.

## AB-015 [HIGH] Production HTTP 500 on multi-clause input 'look examine bulkhead open bulkhead'  · _open_

- game `planetfall` · area `Deck Nine / multi-clause command parsing (production)` · category `other` · target_sha `unknown`
- command: `look examine bulkhead open bulkhead`

Black-box: against Planetfall prod (6kvs9n5pj4...), the single input 'look examine bulkhead open bulkhead' returns HTTP 500 (no body) from a FRESH session at move 0, reproducibly. The server should return a graceful parse failure, not a 500. Near-variants all return 200: 'examine bulkhead open bulkhead', 'look open bulkhead', 'look examine bulkhead open', 'x bulkhead open bulkhead', 'look examine examine examine' -> all 200. Trigger is the specific 3-clause shape look + examine<noun> + open<noun>.

## AB-019 [HIGH] Addressing an absent talkable NPC (Floyd/Blather/Ambassador) leaks into player actions instead of 'not here'  · _open_

- game `planetfall` · area `ConversationHandler / absent talkable NPC direct-address` · category `npc-conversation` · target_sha `unknown`
- command: `floyd|blather|ambassador, <go up|drop diary|take brush> while absent`

ConversationHandler.CollectTalkableEntities only gathers ICanBeTalkedTo characters from inventory + current room. When the named NPC is absent, FindTargetCharacter returns null, the whole input falls through to normal command parsing, and the PLAYER executes the command. State-affecting: 'floyd/blather/ambassador, go up' moves the PLAYER; 'X, drop diary' drops the PLAYER's item; 'X, take brush' -> 'You already have that!'; 'floyd, sing' even hallucinates Floyd singing while absent. The game should always know these named characters and, if addressed while absent, say 'X isn't here.' This is the absent-case gap left by #182 (which handles direct-address only when present). Confirmed for all three ICanBeTalkedTo NPCs.

## AB-046 [HIGH] Meta-verbs (score/look/inventory) incorrectly consume a game turn, accelerating the survival clock into unwarranted deaths  · _open_

- game `planetfall` · area `Engine-wide / turn-clock daemon (affects every room)` · category `turn-accounting` · target_sha `unknown`
- command: `score (or look, or inventory) — any location, narrator off or on`

In authentic Infocom parsers, SCORE, LOOK, and INVENTORY are free meta-verbs that never advance the in-game clock or move counter. In this engine, every one of these commands advances moves by exactly 1 and the in-game time field by exactly 54 ticks, identical to a real action (take/open/movement). Reproduced cleanly in an isolated fresh session (narrator OFF, ruling out narrator involvement): moves=0 time=4558 at game start; after 'score' -> moves=1 time=4671; after 'look' -> moves=2 time=4725 (+54); after 'inventory' -> moves=3 time=4779 (+54); after 'score' again -> moves=4 time=4833 (+54). The in-game clock is confirmed turn-based (fixed +54/turn), not wall-clock, so this directly desyncs pacing from the intended design. Concretely observed harm: replaying the engine's own verified golden walkthrough (extracted from its NUnit test fixtures) command-for-command on live prod, the walkthrough calls 'score' 7 times before a certain point (completely normal player behavior) -- those 7 'free' checks silently burned 7 extra turns (378 extra clock ticks) the golden path never accounts for. The very next scripted command (moving W into the Large Office, which the golden path expects to be safe) instead triggered an unavoidable sleep/hunger death ('...you awake as several ferocious beasts...You have died') that does not occur in the verified walkthrough. A real player who does nothing wrong beyond periodically checking their score/inventory/surroundings can be killed by survival-clock drift entirely outside their control.

## AB-048 [HIGH] Systemic: three call sites re-derive item-possession/interaction-handled with an inconsistent, wrong check instead of trusting the resolver that already got it right  · _filed#362_

- game `planetfall` · area `Systems Corridor West + Robot Shop / systemic: no canonical possession/InteractionHappened check (drop, Floyd-holding-item, nested-container give/show)` · category `take-drop-scope` · target_sha `094a1ed`
- command: `drop board (wrong item resolved); give brush to floyd then examine floyd (short-circuited); show id card to floyd with card still in worn uniform (false denial)`

Consolidates AB-049 and AB-050 (same root cause, filed separately in error - see their entries). Three independent call sites each have a correct signal available (Repository.GetItemInScope's accessibility walk, or InteractionResult.InteractionHappened) but re-derive the answer with a different, narrower, wrong check: (1) TakeOrDropInteractionProcessor.GetItemsToDrop falls back to the unscoped global Repository.GetItem(noun) instead of GetItemInScope, so single-item drop can resolve to the wrong same-named item (6+ FromitzBoardBase-derived items share generic 'board'/'fromitz board' nouns) - drop all and examine both resolve correctly via GetItemInScope, only single-item drop is broken. (2) Floyd.cs:230-235 checks 'result is not null' instead of 'result.InteractionHappened' when delegating to ItemBeingHeld, so a NoNounMatchInteractionResult (non-null, InteractionHappened=false) from the held item short-circuits Floyd's own examine/search/oil/social-verb handling whenever he holds anything. (3) GiveSomethingToSomeoneDecisionEngine.cs:49 and Floyd.cs:377 (RespondToShow) check flat context.Items.Contains(thing) instead of trusting the accessibility walk GetItemInScope already did, so items nested in a worn container (e.g. the starting ID card) falsely fail GIVE/SHOW. Proposed systemic fix: introduce a canonical Repository.IsItemPossessedBy(item, context) helper (possession-terminates-at-player variant of the existing IsItemAccessible walk) and use it in (1) and (3); fix (2) to check .InteractionHappened, matching the established pattern in SimpleInteractionEngine.cs.

## AB-049 [HIGH] Floyd unresponsive to examine/search/oil/social verbs whenever holding an item  · _duplicate-of-AB-048#362_

- game `planetfall` · area `Robot Shop / Floyd (ItemBeingHeld interaction short-circuit)` · category `character-break` · target_sha `094a1ed`
- command: `give brush to floyd; examine floyd`

Floyd.cs:230-235 short-circuits on 'result is not null' when delegating simple interactions to ItemBeingHeld, but ItemBase.RespondToSimpleInteraction returns a non-null NoNounMatchInteractionResult (InteractionHappened=false) when the noun doesn't match the held item. Floyd treats that negative result as final, skipping his own social responses, search, and ICanBeExamined description. Confirmed by toggling: give item -> broken; take item back -> fixed.

## AB-051 [HIGH] Asking Floyd for the fromitz board again rips it back out of an already-solved planetary-defense panel  · _filed#360_

- game `planetfall` · area `Repair Room + Planetary Defense / Floyd fromitz board retrieval (unconditional re-grant, confirmed un-installs a solved puzzle)` · category `puzzle-step` · target_sha `094a1ed`
- command: `put shiny in panel (solve puzzle, score 42->48); floyd, take board (re-ask) -> board yanked from panel, panel empty, score still 48`

FloydLocationBehaviors.HandleFromitzBoardRetrieval calls context.ItemPlacedHere<ShinyFromitzBoard>() unconditionally, gated only on the narration text, not the state mutation. Take()'s only duplicate guard checks context.Items, not the item's actual CurrentLocation, so it silently relocates the board from wherever it currently is the moment Floyd is re-asked, while the narration ('Floyd already did that') implies nothing happened. CONFIRMED escalation: installed the board into FromitzAccessPanel (put shiny in panel -> puzzle solved, score 42->48), then re-asked Floyd -> the installed board was ripped back into inventory; returning to Planetary Defense confirmed the panel socket now empty (second fromitz board gone from actions@loc) while score stayed at 48 (not reverted) -- a solved, scored puzzle silently un-solved by an ordinary companion interaction. Originally also confirmed for the simpler case: board dropped in a different room teleports back on re-ask.

## AB-052 [HIGH] Floyd's scripted "I'll get the mini card" Bio Lab sequence never fires when he's actually turned on (BioLockStateMachineManager silently dead)  · _filed#365_

- game `planetfall` · area `Bio Lock East / Floyd bio-lab card-retrieval sequence` · category `character-break` · target_sha `unknown`
- command: `god mode go computer room; show/examine to set FloydHasExpressedConcern via real dialogue; walk normally into Bio Lock East; wait x11+ -- NeedToGetCard/LookAMiniCard never fires`

Confirmed live on prod (session floyd-hunt8, continuous single session, no restore involved): entered Bio Lock East normally (walked E from Bio Lock West), with Floyd present, genuinely turned on (verified via successful conversation -- Floyd.OnBeingTalkedTo returns a real AI response only when IsOn is true), and ComputerRoom.FloydHasExpressedConcern already legitimately true (set two rooms earlier via the real 'computer is broken' dialogue firing in Computer Room). Waited 11+ consecutive turns (wait/examine/conversation, moves 282-292) in Bio Lock East -- BioLockStateMachineManager.HandleTurnAction's scripted dialogue (LookAMiniCard / NeedToGetCard, the trigger that tells the player to open the door so Floyd can rush in and retrieve the miniaturization card) never appeared once. 'god mode where floyd' confirmed floyd.CurrentLocation correctly reports Bio Lock East, ruling out a stale-reference location mismatch. White-box: HandleTurnAction's only gate before the dialogue branches is '(!isFloydInLab && !isFloydHereAndOn) return empty' -- both preconditions were independently confirmed true, yet the dialogue still never fires. Root-cause candidate found via test-suite audit: BioLockEast is normally a SEPARATE registered ITurnBasedActor from Floyd (Context.RegisterActor(floyd) fires from FloydPowerManager.Activate whenever a player actually types 'activate floyd', which is how every real game reaches this room), so both actors run in the same ProcessActors() loop every turn in production. But EVERY test that exercises this state machine -- all of BioLockEastTests.cs AND the end-to-end WalkthroughBioLock.cs -- sets floyd.IsOn = true by direct property assignment instead of going through real activation, so Floyd is NEVER actually registered as an actor in any existing test; only BioLockEast is. BioLockEastTests.cs even has an explicit comment admitting the gap: 'The integration has an issue where both Floyd and BioLockEast act on the same turn causing double-incrementing of counters... Individual tests verify correctness' -- i.e. the known interaction bug between the two actors was routed around in tests rather than fixed. Net effect: this scripted, 2-point, dramatic 'Floyd sacrifices himself in the Bio Lab' set piece -- one of Floyd's signature moments in the whole game -- is unreachable via its intended trigger in real play. A player gets no in-fiction prompt to open the door; if they guess to open it blind (the only remaining way to discover the sequence exists), HandleDoorOpening's fallback branch kills them instantly ('Opening the door reveals a Bio-Lab full of horrible mutations... the mutations march into the bio-lock and devour you'). Could not run the C# test suite locally to pin the exact line-level mechanism (no dotnet SDK in this harness environment) -- filing on the strength of the live reproduction plus the corroborating test-suite gap and self-admitted known-issue comment.

## AB-061 [HIGH] Machine Shop dispenser: acid/base buttons unpressable by printed labels (narrator falsely narrates dispense), both collapse to 'clear', 'white' miswired to brown  · _filed#419_

- game `planetfall` · area `Machine Shop` · category `parser-pronoun` · target_sha `68f90e8`
- command: `press acid button`

Machine Shop chemical dispenser: the two white buttons the room labels 'BAAS' (base, square) and 'ASID' (acid, round) can only be pressed by SHAPE (press square/round button), not by their printed labels. 'press acid button'/'press base button'/'press asid'/'press baas'/'press white button' all -> 'no effect' (quiet); with narrator ON, 'press acid button' FALSELY narrates 'the dispenser obliges by releasing a stream of liquid into the flask' while the flask stays empty. Both white buttons map to Click('clear') so base and acid are indistinguishable. 'white' is miswired to the brown button. Root cause: MachineShop.cs:97-109 noun switch (no acid/base/asid/baas cases; line 103 'brown button' or 'white' => Click('brown'); lines 106-107 both square+round => Click('clear')). Same false-narration pattern as AB-058/#412, distinct instance. Also (god-mode artifact, NOT a bug): 'set laser to N' gave no effect under a god-mode-contaminated laser; spine confirms it works in normal play.

## AB-081 [HIGH] Disambiguation 'Which X do you mean?' is unanswerable in prod — pending DisambiguationProcessor not persisted across stateless per-request boundary  · _filed#472_

- game `planetfall` · area `Engine / disambiguation (all games)` · category `disambiguation-unanswerable` · target_sha `e795f32`
- command: `examine bedistor; good bedistor`

GameEngine.cs:54 _processorInProgress is an in-memory field (set :908), never serialized into session state (grep: no save/restore). Deployed game is stateless (base64 session, engine rebuilt per request) so the pending disambiguation is null on the answer request -> answer parsed as fresh command. Prod e795f32: 'examine bedistor' prompts, then good/good bedistor/good ninety-ohm bedistor all -> 'no effect'; cards: id/id card/kitchen access card fail, kitchen/shuttle -> movement hijack. Control: white-button 'square' identical with/without prompt (processor never consulted). Direct full command works. Affects cards/bedistors/megafuses/'it'-clarification, both games. Fix: persist pending disambiguation in session. ZIL-independent.

## AB-095 [HIGH] SPECK object never ported: 'shoot speck with laser' (canonical solve + walkthrough tests' own command) fails in prod with 'You don't see any speck here.'  · _filed#517_

- game `planetfall` · area `Strip Near Relay (MECH:computer-repair)` · category `parser-pronoun` · target_sha `42fbf0d`
- command: `god mode go strip near relay; god mode take laser; examine relay; shoot speck with laser`

Relay description names the speck/impurity/blue boulder; all three nouns unresolvable in prod. Only 'shoot relay with laser' works. Masked in CI by base-mappings.json:320-321 which rewrites nounOne speck->relay, so WalkthroughTestOne.cs:348/350 pass while prod fails (same shape as #423).

## AB-101 [HIGH] Chronometer advances flat 54/turn (original pod-trip-only rate): in-game day ~2.7x too short; shuttle locked out on canonical walkthrough route  · _filed#533_

- game `planetfall` · area `MECH:shuttle-alfie-betty / chronometer clock rate` · category `puzzle-step` · target_sha `92a1e22`
- command: `spine to Kalamontee Platform; S; E; slide shuttle access card through slot -> 'evening hours requires special authorization' at time=16758 on Day 1`

PlanetfallContext.TurnTimeIncrement=54 is added unconditionally every turn. In ZIL, 54 applies only while the I-POD-TRIP interrupt is enabled; ordinary movement charges the room's per-direction C-MOVE cost (DEFAULT-MOVE=20) and timeless verbs cost 0. Threshold 6000 and the morning-reset table are both faithfully ported, so only the rate diverges. Day-1 budget is ~25 turns in the port vs ~70+ in the original. Walkthrough CI hides it via the test-only ResetTime hook at WalkthroughTestOne.cs:189 (added in #333). Recoverable by sleeping (ResetToMorning) but undiscoverable, and compounded by #392.

## AB-105 [HIGH] Multi-noun commands (set <dial> to <n>, slide <card> through <slot>) nondeterministically reach no handler and fall through to the narrator  · _open#538_

- game `planetfall` · area `engine-wide` · category `parser` · target_sha `unknown`
- command: `set dial to 419`

CORRECTED from the first version of this entry, which cited 'unlock padlock with key' as evidence and gave a ~10-20% rate. Both were wrong: that command succeeded 100% of the time it was tried, and what looked like a failure was the noGeneratedResponses sentinel being APPENDED after a successful engine response (the turn also queued a Floyd comment). Only a response consisting of the sentinel ALONE indicates a dropped command. The real defect is narrower and sharper: multi-noun / prepositional commands nondeterministically reach no engine handler and fall through to the narrator, ~20-40% of the time on affected phrasings, while ordinary single-noun and movement commands are essentially unaffected. Across 1352 HTTP-200 commands in six prod sessions: 'slide teleportation card through slot' 4/10, 'set dial to 419' 2/4, 'set laser to 1' 2/3, 'set dial to 42' 2/5, 'put shiny in panel' 2/3, 'press 3' 3, 'take fused with pliers' 2, 'put good in cube' 2. All are walkthrough steps; CI is green because UnitTests/IntentMappings/base-mappings.json resolves the intent directly and never exercises the live parser (same blind spot as #526 and #423). Graded HIGH rather than LOW: at run begQ turn 377 a dropped 'set laser to 1' left the laser on its prior setting and the next shot destroyed the microrelay, making the game unwinnable with no indication to the player that the dial command had not landed. Separately and NOT part of this defect: Floyd conversation commands ('floyd, go north') return the sentinel deterministically under quiet because they need the generation client - working as designed.

## AB-106 [HIGH] Floyd's corpse chats and squeals after the Bio-Lab sacrifice: post-mortem paths gate on IsOn, never HasDied  · _filed#545_

- game `planetfall` · area `Bio Lock East (Floyd sacrifice aftermath)` · category `character-break` · target_sha `85925e6`
- command: `look through window (volunteer speech); open door; close door; wait; open door; close door; floyd, are you okay; take floyd`

One turn after the full (correctly-played) sacrifice death scene: 'floyd, are you okay' -> cheerful chat-lambda reply ('Floyd says he is okay now that you are here') because OnBeingTalkedTo gates only on !IsOn and EndSequence deliberately leaves the corpse's IsOn true; 'take floyd' -> living-Floyd refusal ('surprised squeal and moves a respectable distance away') via CannotBeTakenDescription => IsOn ? TakeFloyd : null. Trapped-death branch: narrator answers 'floyd, are you okay' with 'off on his own little adventure' jokes one turn after 'Floyd is dead.' Control case: 'turn off floyd' on the corpse is handled perfectly ('great robot shop in the sky') -- the #493 sweep fixed the actor path and missed these interaction paths. Bonus verifications: sacrifice scene itself fully intact both branches; trapped-death message fires exactly once (AB-014 confirmed FIXED in prod); unprimed door-open death is correct designed behavior.

## AB-113 [HIGH] Stationfall: canonical "class three activation form" phrasing fails to resolve at the autopilot slot  · _filed#568_

- game `stationfall` · area `Spacetruck` · category `puzzle-step` · target_sha `5888e8f`
- command: `put class three activation form in slot`

FormSlotBase.ResolveForm has no NounsForMatching entry for "class three activation form" (has the full title and the shorter "class three form" but not this middle variant), so the command falls through to ContainerBase generic put logic and returns "There's no room." instead of activating the spacecraft. Workaround: "put activation form in slot" works. Blocks the canonical/walkthrough-documented solve; every subsequent wait in the launch sequence then just returns "Time passes..." instead of the scripted liftoff beats.

## AB-123 [HIGH] 'turn on lamp'/'lantern' hallucinates false success when player doesn't have or hasn't found it  · _filed#596_

- game `zork` · area `North of House (turn on lamp)` · category `narrator-hallucination` · target_sha `0e75347`
- command: `new --game zork; n; turn on lamp`

5/5 reproduction: inventory=['leaflet'] only, no lamp anywhere in scope. 'turn on lamp' narrates a full success ('The lamp flickers to life...') every time instead of the correct deflection. Same reproduces for 'lantern' (its own synonym). Control cases through the IDENTICAL code path (GetGeneratedNounNotPresentResponse / NounNotPresentOperationRequest, temp 0.4, explicit NoInventionGuard) correctly deflect: 'turn on candle' (real item, also absent), 'turn on giraffe' (nonexistent), 'take lamp' (different verb, same noun). Root cause: the model's strong genre prior for the single most iconic Zork action ('turn on the lamp') overrides the explicit low-temperature anti-invention instruction specifically for this noun+verb combo -- not a code bug, a prompt-reliability gap. Severity high because this actively misinforms the player about game state (NoInventionGuard's own stated purpose), and the same hallucination in a genuinely dark room could give false confidence against the grue.

## AB-002 [MEDIUM] Death scatters nothing: player keeps full (lit) inventory through resurrection  · _open_

- game `zork` · area `MECH:death-resurrection` · category `death` · target_sha `c31e9ec`
- command: `enter Troll Room and die`

Known engine TODO at DeathProcessor.cs:29-31. Not yet filed as issue.

## AB-003 [MEDIUM] GET / POST early-exit responses return empty inventory while items held  · _fixed#232_

- game `zork` · area `MECH:get-post-parity` · category `get-post-parity` · target_sha `c31e9ec`
- command: `GET state; pronoun 'What item are you referring to?'`

Filed zork#230; fixed by PR #232 (merged). Prod not yet redeployed.

## AB-008 [MEDIUM] Take/drop/put ignores adjectives: 'take the good bedistor' acts on the fused one (examine resolves correctly)  · _filed#244_

- game `planetfall` · area `MECH:planetary-defense-bedistor` · category `parser-pronoun` · target_sha `341a64b`
- command: `take the good bedistor (only fused in scope) -> 'fused to its socket'`

GetItemInScope->HasMatchingNoun uses containment fallback + location-first + no adjective precision; examine's MatchNounAndAdjective resolves correctly, so the paths disagree. Blocks natural puzzle phrasing ('put good bedistor in cube' -> 'you don't have the fused bedistor'). Verified deployed main 341a64b. Filed zork#244.

## AB-009 [MEDIUM] Multi-noun (put/give/slide X in/to Y) still adjective-blind after #244; resolves 'kitchen card' to wrong card  · _filed#246_

- game `planetfall` · area `MECH:access-cards` · category `parser-pronoun` · target_sha `8175684`
- command: `context.HasMatchingNoun('kitchen card') with [shuttle,kitchen] -> Shuttle`

MultiNounEngine.IsItemHere uses raw context/location.HasMatchingNoun (containment, no precise), not the fixed GetItemInScope. #244 patched only single-noun. Confirmed deterministic @8175684. Filed zork#246.

## AB-010 [MEDIUM] Pronoun antecedent too limited: 'them' never resolves to a collection; movement clears 'it' for carried items  · _filed#248_

- game `planetfall` · area `MECH:pronouns` · category `parser-pronoun` · target_sha `8175684`
- command: `take all; drop them -> 'What item are you referring to?'`

context.LastNoun is a single noun string; 'them' only honored for a single IPluralNoun (no collection). MoveEngine/MultiNounEngine clear LastNoun unconditionally, so 'take lantern; east; drop it' fails though still carried. Deterministic @8175684. Filed zork#248.

## AB-014 [MEDIUM] Bio-lock: 'Floyd is dead' message repeats every turn after he dies trapped in the lab  · _open_

- game `planetfall` · area `Bio Lock East / Floyd lab sacrifice (non-solution: never reopen door)` · category `puzzle-step` · target_sha `unknown`
- command: `wait (x3) in BioLockEast with LabSequenceState=NeedToReopenDoor`

If the player never reopens the bio-lock door after Floyd knocks (NeedToReopenDoor state), Floyd dies. But the state stays NeedToReopenDoor and BioLockEast remains a registered actor, so the death announcement 'You hear a final metallic scream... Floyd is dead.' re-fires on EVERY subsequent turn forever. Player-death non-solution paths are clean (DeathProcessor resets); only this Floyd-dies path leaks.

## AB-018 [MEDIUM] 'enter pod' (valid noun) routed to generic refusal/mock instead of 'bulkhead is closed'  · _open_

- game `planetfall` · area `Deck Nine / enter-pod routing (EnterSubLocationEngine)` · category `parser-pronoun` · target_sha `unknown`
- command: `enter pod / board pod (Deck Nine)`

The escape pod is a valid object: BulkheadDoor.NounsForMatching includes 'pod'. But 'enter/board pod' is classified as an EnterSubLocationIntent, and EnterSubLocationEngine only enters ISubLocation items. 'pod' resolves (via GetItemInScope) to BulkheadDoor, which is NOT an ISubLocation, so the engine emits a generic 'cannot go that way' -> the narrator renders it as a mock of a valid command. With the bulkhead closed it should say 'The escape pod bulkhead is closed.' The 'escape pod door' phrasing works; bare 'pod' does not.

## AB-020 [MEDIUM] 'it' loses its antecedent across movement in production (Planetfall 1.6.2) despite #248  · _open_

- game `planetfall` · area `Production pronoun resolution / it-across-movement (Planetfall)` · category `parser-pronoun` · target_sha `unknown`
- command: `take X; examine it; <move>; drop it`

In prod 1.6.2: take <item>; examine it (resolves correctly); <move>; drop it -> 'You don't have that!' / 'invisible <room>' - the carried-item antecedent is lost after a move. #248/#253 claimed to fix exactly this and its deterministic UnitTest (PronounResolutionTests.It_AfterMove_StillResolves_ForCarriedItem, Zork lantern) PASSES on main - so the engine seam works, but the production path (AI pronoun resolver and/or per-turn processing) does not honor the preserved LastNoun. Reproduced 3x cleanly (Feinstein intro AND calm Mech area). 'it' WITHOUT a move resolves fine (take brush; examine it; drop it -> Dropped).

## AB-023 [MEDIUM] Physical verbs on the bulkhead (knock/hit/kick/bang) return an EMPTY response  · _open_

- game `planetfall` · area `Deck Nine / bulkhead unhandled-verb empty response` · category `other` · target_sha `unknown`
- command: `knock on the bulkhead`

On Deck Nine, 'knock on the bulkhead', 'bang on the bulkhead', 'hit the bulkhead', 'kick the bulkhead' all return a completely empty response (blank line) - in prod AND white-box (len=0). Bare 'knock' works ('Your knuckles rap against the air...') and 'knock on the wall' works (narrator flavor). The difference: 'bulkhead' resolves to the real BulkheadDoor object, so the engine routes the verb to it, gets an empty/handled-but-blank result, and returns that instead of falling through to the narrator the way the no-object 'wall' case does. The bulkhead is the prominently-described escape-pod door, so this is a very natural thing for a new player to type.

## AB-024 [MEDIUM] 'look at <noun>' returns the room description instead of examining the noun  · _open_

- game `planetfall` · area `Deck Nine / global` · category `parser-routing` · target_sha `unknown`
- command: `look at uniform`

## AB-025 [MEDIUM] look-at issue filed  · _filed#283_

- game `planetfall` · area `global` · category `parser-routing` · target_sha `unknown`
- command: `look at uniform`

## AB-026 [MEDIUM] Bare quoted speech and untargeted 'say' don't route to the present ITalkable NPC  · _open_

- game `planetfall` · area `Reactor Lobby / conversation` · category `conversation-routing` · target_sha `unknown`
- command: `"you are a fool"`

## AB-027 [MEDIUM] AB-026 filed  · _filed#284_

- game `planetfall` · area `conversation` · category `conversation-routing` · target_sha `unknown`
- command: `"you are a fool"`

## AB-032 [MEDIUM] Admin Corridor South: examining ANY object returns the crevice description (catch-all swallows all examines)  · _open_

- game `planetfall` · area `Planetfall/Admin Corridor South` · category `location-examine-override` · target_sha `unknown`
- command: `examine chronometer`

## AB-033 [MEDIUM] Admin Corridor South examine catch-all — filed  · _filed#291_

- game `planetfall` · area `Planetfall/Admin Corridor South` · category `location-examine-override` · target_sha `unknown`
- command: `examine chronometer`

## AB-036 [MEDIUM] Rift: 'place ladder across rift' narrates losing the ladder even when you don't have one  · _open_

- game `planetfall` · area `Planetfall/Admin Corridor (rift)` · category `stale-state-message` · target_sha `unknown`
- command: `place ladder across rift`

## AB-037 [MEDIUM] Rift bridging: 'place/put ladder across rift' narrates losing a ladder that isn't there  · _open_

- game `planetfall` · area `Admin Corridor` · category `stale-state-message` · target_sha `unknown`
- command: `place ladder across rift (with no ladder in game)`

At Admin Corridor (rift), with NO ladder anywhere (not in inventory, not in room - confirmed via look), 'place ladder across rift' AND 'put ladder across rift' both print 'The ladder, far too short to reach the other edge of the rift, plunges into the rift and is lost forever.' By contrast 'extend ladder' correctly says it's not here, and 'take ladder' correctly refuses. The rift-bridge handler runs its too-short/lost branch unconditionally without checking ladder presence. Also: 'throw ladder across rift' loses a ground (un-held) ladder, and the un-extended ladder is lost permanently on place with no warning (rift is on critical path = softlock).

## AB-039 [MEDIUM] Magnet puzzle: canonical 'get key with magnet' unrecognized; narrator falsely calls the steel key 'non-magnetic', steering players off the solution  · _open_

- game `planetfall` · area `Admin Corridor South` · category `narrator-contradiction` · target_sha `unknown`
- command: `get key with magnet`

At Admin Corridor South, only 'put/place/hold magnet on/over/beside crevice' solves the key puzzle (AdminCorridorSouth.cs:80-81). The original's canonical solve 'get/take/attract key WITH magnet' (key as target, magnet as tool; ZIL KEY-F compone.zil:980-982) is unrecognized and falls through to the AI narrator, which improvises a refusal asserting the key is 'stubbornly non-magnetic' - a direct CONTRADICTION of the puzzle's own success text ('a piece of metal leaps from the crevice and affixes itself to the magnet. It is a steel key!'). Also 'put magnet in crevice' (natural phrasing of the actual solution) gets an AI refusal calling it useless. Net: the narrator tells the player the correct approach won't work and states a false fact about the key.

## AB-040 [MEDIUM] Timber Room west exit silently fails with empty response when player carries any item  · _open_

- game `zork` · area `Timber Room / narrow passage` · category `movement` · target_sha `unknown`
- command: `W`

W exit is listed in the exits envelope for Timber Room (exits=['E','W']) but attempting to go west while carrying any item produces a completely blank response in both narrator-on and narrator-off mode. No 'can't go' message, no 'too narrow' message, nothing. Engine consumes a turn but location doesn't change. Moving west works when the player carries nothing (empty-handed). Reproduced from Mine Entrance → W → N (bat) → Down → Down → W (Timber Room) → W.

## AB-041 [MEDIUM] Timber Room west exit silently fails with empty response when player carries any item  · _filed#309_

- game `zork` · area `Timber Room / narrow passage` · category `movement` · target_sha `unknown`
- command: `W`

W exit listed in exits envelope but produces blank response + consumed turn when player carries anything. Works empty-handed (reaches Drafty Room).

## AB-042 [MEDIUM] Bat Room: vampire bat description appears twice on room entry (engine duplicates NPC text)  · _open_

- game `zork` · area `Bat Room` · category `examine-scenery` · target_sha `unknown`
- command: `N (into Bat Room from Squeaky Room)`

Entering the Bat Room from the south causes the vampire bat description to appear twice in both quiet and narrator-on mode. The line 'In the corner of the room on the ceiling is a large vampire bat who is obviously deranged and holding his nose.' is printed twice consecutively. Reproducible on every entry. The 'look' command with narrator ON shows it only once (narrator rewrites full room description, masking the duplicate), but movement-triggered room entry shows both copies. The garlic held by the player causes the bat to stay (correct mechanic) but the description is still doubled.

## AB-043 [MEDIUM] Bat Room: vampire bat description appears twice on room entry (engine duplicates NPC text)  · _filed#311_

- game `zork` · area `Bat Room` · category `examine-scenery` · target_sha `unknown`
- command: `N (into Bat Room from Squeaky Room)`

Bat NPC description doubled on movement entry. look with narrator ON shows once (masks bug). Narrator-on movement shows doubled text.

## AB-044 [MEDIUM] "look at <noun>" returns room description instead of examining (Zork I)  · _filed#312_

- game `zork` · area `global / look-at parser` · category `examine-scenery` · target_sha `unknown`
- command: `look at mailbox`

look at <single-word noun> collapses to bare room look. look at <two-word noun> works. examine always works. Same root cause as #283 (Planetfall).

## AB-050 [MEDIUM] GIVE/SHOW falsely say 'You don't have the X!' for items nested in a worn container  · _duplicate-of-AB-048#362_

- game `planetfall` · area `Robot Shop / Floyd SHOW + general GIVE (nested-container possession check)` · category `character-break` · target_sha `094a1ed`
- command: `show id card to floyd; give id card to floyd (ID card still inside worn uniform)`

GiveSomethingToSomeoneDecisionEngine.cs:49 and Floyd.cs:377 (RespondToShow) both re-check possession with the flat 'context.Items.Contains(thing)' after Repository.GetItemInScope already resolved the item via the recursive/accessibility-aware GetAllItemsRecursively + IsItemAccessible walk. Any item nested one level inside a worn/carried container (e.g. the starting ID card inside the Patrol uniform) resolves fine for examine/take/read but GIVE/SHOW falsely deny possession. General engine bug (shared GiveSomethingToSomeoneDecisionEngine<T>), most visible via Floyd since he is the primary give/show target.

## AB-054 [MEDIUM] Jumping into the rift never triggers the written death - always misrouted to the generic movement-failure message  · _filed#369_

- game `planetfall` · area `Admin Corridor / Admin Corridor North (rift, RiftLocationBase)` · category `puzzle-step` · target_sha `unknown`
- command: `jump into rift / jump over rift / jump rift / enter rift at Admin Corridor or Admin Corridor North (ladder not placed) -- all give the movement-failure message, never the death`

RiftLocationBase.RespondToSimpleInteraction (Planetfall/Location/Kalamontee/Admin/RiftLocationBase.cs:31-34) has a deliberate death branch for verb=jump/leap + rift-noun, but it is unreachable in live play. Confirmed on prod in both play and quiet mode, from both AdminCorridor and AdminCorridorNorth: 'jump into rift', 'jump over rift', 'jump rift' (bare noun, no preposition), and 'enter rift' all produce the generic 'The rift is too wide to jump across.' movement-failure message instead. That string only exists as AdminCorridor.Map()/AdminCorridorNorth.Map()'s Direction.N/S CustomFailureMessage, proving these inputs are being classified as MoveIntent{Direction=N/S} by the AI complex-intent parser and routed through MoveEngine, never reaching RiftLocationBase's SimpleIntent handler at all. Bare 'jump' (no noun) correctly does NOT trigger death, confirming the misroute is specific to verb+rift-noun combos. Zero test coverage anywhere exercises the jump+rift death branch; the existing 'too wide to jump' test (AdminCorridorTests.CannotGoNorth_WithoutLadder) uses bare 'n' input, not 'jump', so the suite doesn't codify this as intended. No ZIL access this session to confirm original JUMP handling, but the C# itself proves the intent (a full DeathProcessor call sits there unreachable) - this is a routing/parsing defect, not a faithful-cruelty judgment call.

## AB-055 [MEDIUM] Opening an empty canteen gives a completely blank response - no player feedback  · _filed#370_

- game `planetfall` · area `Kitchen / Canteen (canteen-filling mechanic)` · category `container` · target_sha `unknown`
- command: `take canteen (Mess Hall); open canteen -- blank response, no feedback at all, in both play and quiet mode`

Canteen.cs:31-34 overrides NowOpen to unconditionally return string.Empty, and OnOpening (Canteen.cs:36-42) only returns text when the canteen has contents (if Items.Any()) -- for an empty canteen both halves of OpenAndCloseInteractionProcessor.OpenMe's concatenation (NowOpen + OnOpening) are empty, so the response is totally blank even though IsOpen correctly flips to true underneath. Confirmed on prod, reproducible 3x in both play and quiet mode: 'open canteen' on the canteen exactly as taken from Mess Hall (its natural pristine state) returns nothing at all -- the harness oracle auto-flagged it as an empty narrator response. Contrast: opening the SAME canteen once filled with protein liquid correctly shows 'Opening the canteen reveals a quantity of protein-rich liquid.' A sibling container, SurvivalKit.cs:14-20, has the correct pattern (NowOpen returns 'Opened. ' when empty, custom text only when there's something to describe) that Canteen.cs should have followed but doesn't.

## AB-056 [MEDIUM] Leaving the shuttle control cabin at the arrival moment skips the speed-based crash/death consequence  · _filed#373_

- game `planetfall` · area `Alfie/Betty Control East+West (shared ShuttleControl base class)` · category `puzzle-step` · target_sha `unknown`
- command: `activate shuttle; push lever once, never touch it again; wait through entire tunnel (speed climbs to 120+); on the 'approaching a brightly lit area' turn, next command W (escapes, no consequence) vs any other command e.g. score (retroactive crash/death fires)`

A player who pushes the lever once and never decelerates (ignoring the Limit 45 sign and Begin Deceleration warning, speed climbs unchecked to 120+) should face a speed-based Arrived() consequence on arrival. Confirmed A/B on prod: same reckless setup both times, differing only in the command typed on the turn the 'approaching a brightly lit area' landmark appears. Typing W (leave cabin) as the next command escapes with zero consequence. Typing anything else (score) retroactively triggers the crash/death message on that turn instead. Root cause: ShuttleControl.cs's Move() checks TunnelPosition==EndOfTunnel at its TOP before incrementing, so the turn TunnelPosition goes 23->24 just prints the landmark and increments, WITHOUT calling Arrived() (the actual crash/death computation) - that's deferred to a separate later Act() cycle. But DoorIsClosed becomes false the instant TunnelPosition hits 24, so the door is already open at that moment, and if the player leaves via CanLeave(), OnLeaveLocation() immediately deregisters the shuttle as an actor and resets Activated=false, permanently skipping the pending Arrived() call since movement processing precedes actor processing in the turn pipeline. The developer's own code comment states explicit design intent ('speed... make sure you decelerate to a reasonable speed before you enter the station'), directly contradicted by this exploit. Both AlfieControlEast/West and BettyControlEast/West extend the same generic ShuttleControl<TCabin,TControl> base class, so one root cause affects both shuttle lines. No ZIL access this session, but this is an engine-architecture timing bug (actor deregistration racing a deferred consequence check), not a faithful-cruelty judgment call.

## AB-057 [MEDIUM] Fatigue warning while already in a dorm bunk never triggers sleep; 'sleep' says 'Civilized members of society usually sleep in beds' while in a bed  · _filed#392_

- game `planetfall` · area `MECH:sleep` · category `other` · target_sha `128cae8`
- command: `lie down (while WellRested) -> wait until weary -> sleep`

If the player lies in a dorm bunk BEFORE getting tired ('You are now in bed'), then becomes weary in bed, the fatigue escalation emits the generic 'find a nice safe place to sleep' warning and never queues fall-asleep, so 'sleep' refuses with 'Civilized members of society usually sleep in beds' while the player is in the In Bed sublocation. A/B: get up + lie down while weary ('soft and comfortable') -> sleep works. Root cause: PlanetfallContext.cs:226-245 / SleepNotifications.GetNotification (SleepNotifications.cs:90-106) have no 'CurrentLocation is BedLocation' branch; SleepProcessor.cs:28-34 keys off FallAsleepQueued which this path never sets.

## AB-058 [MEDIUM] Comm Room message-playback button only matches bare 'button'; label 'Mesij Plaabak' + descriptors fall to narrator, which falsely claims playback  · _filed#412_

- game `planetfall` · area `Comm Room` · category `narrator-hallucination` · target_sha `68f90e8`
- command: `press mesij plaabak`

The Comm Room's glowing 'Message Playback' button (CommRoom.cs:109) matches only the bare noun 'button'. Its printed label 'Mesij Plaabak' (CommRoom.cs:131), plus 'playback button' / 'message playback button' / 'glowing button', all miss the handler and fall through to the AI narrator, which falsely narrates success ('The console obligingly plays back the message') without ever delivering the Feinstein transmission. Only 'press button' works. Contrast: the pour handler (CommRoom.cs:40-41) accepts rich synonyms, showing the intended pattern. ZIL sub-checkout absent -> internal-consistency bug provable from the engine's own presented text.

## AB-059 [MEDIUM] Holding both elevator access cards: drop upper/lower card fails 'You don't have that!' (take/drop resolution ignores adjective)  · _filed#414_

- game `planetfall` · area `Plan Room` · category `parser-pronoun` · target_sha `68f90e8`
- command: `drop upper elevator access card`

With both upper+lower elevator access cards in scope (a normal state per closed #119: upper from Small Office desk, lower from Floyd), 'drop upper elevator access card' AND 'drop lower elevator access card' both return 'You don't have that!' despite both being held; nothing drops. 'examine <full card name>' resolves correctly, so the take/drop path specifically mis-handles the ambiguous-but-specific noun. Cards share nouns incl. 'card'/'access card' (Upper/LowerElevatorAccessCard.cs:7-11); ElevatorAccessCard.cs:9-11 strips 'elevator access card' from NounsForPreciseMatching to force specificity, but retained 'card' still matches both; GetPreciseMatchInScope (Repository.cs:159-177) returns room-first wrong card, DropIt (TakeOrDropInteractionProcessor.cs:189-190) then says 'You don't have that!'. Did NOT test elevator-slide impact.

## AB-062 [MEDIUM] Bio Lock East: 'look through window' shows the room instead of the Bio Lab view, though the handler explicitly tries to support it  · _filed#423_

- game `planetfall` · area `Bio Lock East` · category `parser-pronoun` · target_sha `68f90e8`
- command: `look through window`

At Bio Lock East, 'look through window' (the natural window command + the walkthrough's step-301 command) shows the ROOM description instead of the view into the Bio Lab (mutants + magnetic-striped mini card). 'examine window'/'look at window'/'look in window' all correctly show the Bio Lab view. Root cause: BioLockEast.cs:23-30 explicitly tries to support 'look through window' (checks OriginalInput.Contains('through')) but gates it on action.Match(LookVerbs, ['window']), which the prod parse of 'look through window' doesn't satisfy (the 'through' preposition disrupts verb/noun extraction), so it falls to base -> bare look -> room. Second branch (ExamineVerbs) catches examine/look-at/look-in. Same pattern at RadiationLab.cs:36 (crack) -- possibly systemic. Setup note: navigation reached Bio Lock East legitimately (chronometer reset at 176 for Alfie); run ended at score 42 vs spine ~54 (a divergence during the long drive) but the window handler is unaffected -- examine window shows the correct view -- so the finding is not a state confound.

## AB-064 [MEDIUM] Rift throw handler resolves target via global lookup: deletes out-of-scope items across the map + re-narrates already-lost items  · _filed#429_

- game `planetfall` · area `Admin Corridor North (rift)` · category `state-scope` · target_sha `unknown`
- command: `throw laser into rift`

RiftLocationBase.cs:11-26 'throw <item> into rift' resolves nounOne via global Repository.GetItem with no possession/scope/state guard. Divergence A: 'throw laser into rift' (laser in Mech) / 'throw canteen into rift' (canteen in Kitchen) delete those items across the map with false success (softlock vector for critical items). Divergence B: re-throwing an already-lost item (diary, CurrentLocation=null) re-narrates 'sails gracefully into the rift'. Same bug class #297 fixed for the sibling ladder-place handler in AdminCorridor.cs, never applied to this shared throw routine. Prod-confirmed via harness.

## AB-065 [MEDIUM] Cryo-Elevator button fires on push-verb alone: 'push wall'/'push floor' operates the elevator (instant death after arrival)  · _filed#430_

- game `planetfall` · area `Cryo-Elevator (Lawanda LabOffice)` · category `noun-guard` · target_sha `unknown`
- command: `push wall`

CryoElevatorButton.cs:17-21 gates on MatchVerb(PushVerbs) only, no noun check. Room contains only this button; LocationBase offers the action to it regardless of noun, so 'push wall' starts the escape countdown ('The elevator door closes just as the monsters reach it!...') and 'push floor' reaches the same button (CountdownActive -> 'Nothing happens'). After AlreadyArrived, any push routes to the hilarious-death ending. Sibling RedButton/WhiteButton/BlackButton correctly guard with MatchNounAndAdjective(NounsForMatching). Prod-confirmed.

## AB-070 [MEDIUM] Admin Corridor South: 'You don't have the curved metal bar' fires for ANY two-noun command when the magnet is on the floor there  · _filed#436_

- game `planetfall` · area `Admin Corridor South` · category `match-on-text-not-state` · target_sha `unknown`
- command: `put brush in uniform (magnet on floor here)`

AdminCorridorSouth.cs:68-77 RespondToMultiNounInteraction returns 'You don't have the curved metal bar.' whenever !HasItem<Magnet> && Magnet.CurrentLocation==this, BEFORE and independent of the magnet/key-fishing match logic (lines 89+). No verb/noun gate, so every MultiNounIntent is swallowed. Prod-confirmed: hold magnet -> 'put brush in uniform' handled normally; drop magnet; 'put brush in uniform' -> 'You don't have the curved metal bar.' Multi-noun analog of already-fixed examine catch-all #291 (same file, RespondToSimpleInteraction).

## AB-071 [MEDIUM] Laser depression accepts TWO batteries (SpaceForItems defaults to 2); firing uses FirstOrDefault so a fresh battery added without removing the old is ignored  · _filed#437_

- game `planetfall` · area `Tool Room (laser capacity)` · category `container-false-capacity` · target_sha `unknown`
- command: `put fresh battery in laser (old still inside)`

Laser.cs has CanOnlyHoldTheseTypes=[BatteryBase] but no SpaceForItems override -> ContainerBase default 2; batteries are Size 1, so HaveRoomForItem admits a second. Prod-confirmed: put old battery in laser, put fresh battery in laser both 'resting in the depression'; inventory lists 'The laser contains: An old battery, A new battery'. TryFireLaser reads Items.FirstOrDefault (old, depleted in real play) so inserting fresh without removing old leaves the laser non-functional. Fix: SpaceForItems => 1. Sibling of #434 (same item, examine hardcode).

## AB-077 [MEDIUM] Metal cube socket accepts a 2nd bedistor: good bedistor drops in beside the fused one, 'fixing' course control with the broken part still socketed (pliers step skipped)  · _filed#462_

- game `planetfall` · area `Course Control (LargeMetalCube)` · category `container-capacity` · target_sha `e795f32`
- command: `put fused bedistor in cube; put good bedistor in cube`

LargeMetalCube.cs: CanOnlyHoldTheseTypes=[BedistorBase] but NO SpaceForItems override -> ContainerBase default 2; ships StartWithItemInside<FusedBedistor>; placing a GoodBedistor fires CourseControl.ItIsFixed. Both bedistors size 1 so fused(1)+good(1)<=2. Prod e795f32: re-seat fused, 'put good bedistor in cube'->'Done. The warning lights go out...'; examine cube shows BOTH fused+good. Course control reads fixed with the broken part still in; pliers-removal sub-puzzle skippable. Sibling FromitzAccessPanel caps at 4; laser #437 capped to 1. Fix: SpaceForItems=>1. Anti-pattern #6. ZIL-independent.

## AB-078 [MEDIUM] 'Permanently broken' send console is recoverable: after wrong-color shutdown, correct black->gray pour still fixes it (+6, sends distress call)  · _filed#463_

- game `planetfall` · area `Comm Room (coolant send console)` · category `matching-command-not-state` · target_sha `e795f32`
- command: `pour flask into hole (wrong); then black; then gray`

CommRoom.cs PourLiquid (~L54) has NO guard on SystemIsCritical/IsFixed; PermanentlyBroken (~L89) sets SystemIsCritical=true but never changes CurrentColor, so black->gray progression still runs NextColor->Fixed (+6, MarkCommunicationsFixed). Prod e795f32: pour red->'Shuteeng Down Awl Sistumz...send console shuts down' (room 'dark'); pour black->'all go off except one, a gray light'; pour gray->'help message is now being sent' (+6). Permanent shutdown recovers. Also: PermanentlyBroken re-narrates on repeat wrong pour (no guard); CriticalDescription('dark') vs 'gray light' progress contradiction. Anti-pattern #1/#2. ZIL-independent.

## AB-079 [MEDIUM] Betty exit destination keyed off AlfieControlEast (wrong car) not BettyControlEast — exiting Betty after Alfie moves teleports you to the wrong station  · _filed#468_

- game `planetfall` · area `Shuttle Car Betty` · category `disambiguation-wrong-target` · target_sha `e795f32`
- command: `activate alfie east; nudge; go lawanda platform; north; north`

ShuttleCarBetty.cs:17 reads AlfieControlEast.TunnelPosition (Alfie's control) to pick Lawanda/Kalamontee; should read BettyControlEast. Cars move independently; AlfieControlEast.Arrived resets only West so East stays non-zero after a trip. Prod e795f32: nudge Alfie East off 0, board Betty at Lawanda, exit north -> Kalamontee Platform (wrong, no ride). Alfie's own exit (ShuttleCarAlfie.cs:17) correctly reads AlfieControlEast. Copy-paste wiring error. Related #461. ZIL-independent.

## AB-080 [MEDIUM] FlaskUnderSpout set once, never reset: after taking the flask back, room still shows it under the spout and pressing a button fills the flask in-hand  · _filed#469_

- game `planetfall` · area `Machine Shop (flask/spout)` · category `state-flag-not-reset` · target_sha `e795f32`
- command: `put flask under spout; take flask; look; press red button`

MachineShop.cs FlaskUnderSpout written true only at :44 (put-under-spout handler), never set false anywhere (grep-confirmed); Flask.cs has no OnBeingTaken. So flag sticks true. Prod e795f32: put flask under spout -> take flask -> look still 'Sitting under the spout is a glass flask' while flask in inventory; press red button -> 'flask fills with red' in-hand (Click :162 gates on flag not flask position; desc :183 same). Reachable in normal play (put then take). Fix: reset flag on take, or check flask.CurrentLocation is MachineShop. ZIL-independent.

## AB-088 [MEDIUM] take <unresolvable noun> silently takes the room's only takeable item and reports a bare 'Taken.'  · _filed#502_

- game `planetfall` · area `Engine / take resolution (all games)` · category `take-drop-scope` · target_sha `b8dc239`
- command: `take xyzzy (in a room with exactly one takeable item)`

GameEngine/Item/ItemProcessor/TakeOrDropInteractionProcessor.cs:144-170 GetItemsToTake delegates noun->item resolution to the AI list-parser scoped to the room description, then acts on a single returned candidate with no check that it matches the noun the player typed. With one takeable item present the parser returns it for any noun. Zero and 2+ candidates behave correctly only incidentally. GetItemsToDrop has the same shape. NOT TakeOnlyAvailableItemProcessor - that path echoes the chosen item.

## AB-089 [MEDIUM] Sliding an access card fails silently when the card is in a carried container (SlotBase HasItem<T> is top-level only)  · _filed#503_

- game `planetfall` · area `MECH:access-cards / SlotBase (all six card devices)` · category `MECH:access-cards` · target_sha `b8dc239`
- command: `put kitchen access card in pocket ; slide kitchen access card through slot`

Planetfall/Item/Kalamontee/Admin/SlotBase.cs:45-46 gates the success path on context.HasItem<TAccessCard>(), which is Items.OfType<T>().Any() (GameEngine/Context.cs:294-297) - top level only. The wrong-card branch at SlotBase.cs:67 uses context.HasMatchingNoun(...) which defaults lookInsideContainers:true. The two possession checks in one method disagree; the stricter one guards the path that matters. Falls through to NoNounMatchInteractionResult -> narrator, so the failure is silent.

## AB-091 [MEDIUM] Elevator Lobby description and 'examine door' report the raw door flag: lobby says a door is open while going that way answers 'The door is closed.'  · _filed#505_

- game `planetfall` · area `Elevator Lobby (MECH:elevators)` · category `examine-scenery` · target_sha `b8dc239`
- command: `press blue button ; ride upper elevator to Tower Core ; return to lobby ; look ; n`

Planetfall/Location/Kalamontee/ElevatorLobby.cs:76-80 GetContextBasedDescription uses only Door.IsOpen, while Map (:26-43, added by #456) requires IsOpen && InLobby - and its own comment says the shared door flag cannot say which floor the car is on. ElevatorBase.cs:62-64 sets InLobby=!InLobby AND IsOpen=true on arrival, so a car parked at its far end leaves the flag open with the car away. The 'also' clause and ElevatorDoorBase.ExaminationDescription share the same raw-flag defect. Third surface of the split fixed one side at a time by #450 and #456.

## AB-092 [MEDIUM] Lab Office description hardcodes 'A closed door to the west' — never reflects OfficeDoor.IsOpen; ZIL branches on OPENBIT  · _filed#512_

- game `planetfall` · area `Lab Office (Lawanda endgame)` · category `examine-scenery` · target_sha `189edc2`
- command: `god mode go lab office; press red button; open door; look; examine door`

look reports 'A closed door to the west' while exits=['S','W'], 'examine door' says open, and the room's own M-END text says 'Through the open doorway'. LabOffice.cs:11-19 GetContextBasedDescription is a plain literal; Map() and OfficeDoor.ExaminationDescription both use the live flag.

## AB-096 [MEDIUM] Helipad has no Scenery at all: vehicle/helicopter, fence, staircase, rotor blades all unrecognized; 'enter vehicle' fails while 'enter helicopter' works  · _filed#519_

- game `planetfall` · area `Helipad (Tower)` · category `examine-scenery` · target_sha `42fbf0d`
- command: `god mode go helipad; look; examine helicopter; examine fence; examine staircase; examine rotor blades; fly helicopter; enter vehicle`

All four nouns in the room's own description return the no-effect sentinel. Sibling Helicopter.cs (interior) DOES define Scenery + examine controls, so the pattern was understood and the Helipad missed. ZIL attaches HELICOPTER-OBJECT and STAIRS as local-globals and FENCE as a pseudo.

## AB-098 [MEDIUM] Floyd conversationally denies he can give back/drop an item he's holding; take <item> already works  · _filed#521_

- game `planetfall` · area `Mech Corridor (Floyd conversation)` · category `npc-conversation` · target_sha `95e610d`
- command: `activate floyd; give brush to floyd; floyd, give me the brush; floyd, drop the brush; take brush`

give brush to floyd -> he holds it. 'floyd, give me the brush' / 'floyd, drop the brush' both decline in-character, the second asserting he 'cannot drop things' as a general claim. 'take brush' (direct command) succeeds instantly, proving the claim false. Root cause: Floyd.OnBeingTalkedTo routes conversation straight to the external chat service with no visibility into Floyd.ItemBeingHeld or the take-from-Floyd mechanic; only the Repair Room bridges conversational intent to real state changes (fromitz board fetch, small door), via FloydLocationBehaviors.cs. Scope: specifically the give-back/drop-held-item case, not a request for every conversational Floyd command to map to a mechanic -- 'open yourself'/'shut yourself down' are reasonable to decline in-character and were NOT filed.

## AB-099 [MEDIUM] 'Crash shut' emergency bulkheads don't block Deck Nine Up/East; walking out causes a death the original prevents  · _filed#529_

- game `planetfall` · area `Deck Nine (Feinstein explosion sequence)` · category `movement` · target_sha `92a1e22`
- command: `new planetfall prod; wait x11; then 'east' (or 'up')`

At TurnWhenFeinsteinBlowsUp+1 the game narrates both emergency bulkheads crashing shut, but DeckNine.Map uses unconditional Go<Gangway>()/Go<ReactorLobby>() with no gating item. CorridorDoor/GangwayDoor were never ported to C#. Player walks through the 'sealed' bulkhead and dies next turn. Control arm (wait) does not die, proving the death comes from leaving, not a timer.

## AB-100 [MEDIUM] Death silently auto-restarts a fresh game instead of prompting RESTART/RESTORE/QUIT; player never gets a chance to RESTORE  · _filed#531_

- game `planetfall` · area `MECH:death-resurrection (engine-wide)` · category `death` · target_sha `92a1e22`
- command: `new planetfall prod; wait x11; east  (also: drown at Underwater; Crag->down)`

On death the engine prints the death text + score + Gishen IV line, then immediately calls RestartAfterDeath, wiping Repository and Context and returning the new game's opening room in the SAME response. No prompt, no pause; the next command is processed as an ordinary command in the new game. Original ZIL FINISH blocks on a READ and branches RESTART/RESTORE/QUIT. Observed on 3 unrelated deaths, so it is the general death path. Complements open issue #206 (win side), whose premise that 'death already ends a run' is disproved.

## AB-103 [MEDIUM] take <noun> with no matching item in the room silently takes an item out of your own pocket  · _open#536_

- game `planetfall` · area `Kitchen` · category `take-drop-scope` · target_sha `unknown`
- command: `take lower card`

PR #508 (2.0.6) guards the SINGLE-candidate branch of TakeOrDropInteractionProcessor with ItemThePlayerActuallyNamed, but the ZERO-candidate fallback (GameEngine/Item/ItemProcessor/TakeOrDropInteractionProcessor.cs:159-163) still does a bare Repository.GetItemInScope(action.Noun, context) and takes whatever it returns. The ID card's bare noun 'card' (Planetfall/Item/Feinstein/IdCard.cs:7) matches any '<x> card' phrase, so in the Kitchen with no card on the floor (Floyd's RNG-gated reveal had not fired), 'take lower card' answered a bare 'Taken.' and pulled the ID card out of the worn uniform pocket. Score unchanged, no message identifying what was taken. Same defect family as issue #502; not a regression - the fallback predates #508.

## AB-104 [MEDIUM] take <noun> in a multi-item room takes every item in the room, not the one named  · _open#537_

- game `planetfall` · area `Infirmary` · category `take-drop-scope` · target_sha `unknown`
- command: `take medicine`

The multi-candidate branch of TakeOrDropInteractionProcessor (items.Length > 1) is also unguarded by PR #508's ItemThePlayerActuallyNamed. In the Infirmary, 'take medicine' picked up the medicine bottle, the red spool and the medical robot breastplate - three objects the player never named - while the medicine itself stayed inside the bottle. PR #508 states the intended post-fix behavior is that 'the take now follows the noun and picks up the medicine'; in the single-candidate case it correctly refuses to take the room's lone item, but it does not pick up the medicine either.

## AB-107 [MEDIUM] Floyd returns from wandering silently when return-message generation fails - no canned fallback  · _filed#549_

- game `planetfall` · area `Infirmary (Floyd grief-wander return)` · category `npc-conversation` · target_sha `85925e6`
- command: `enter Infirmary with Floyd; wait (Lazarus scene fires, Floyd runs out); wait x10 (no return message); look (robot listed); floyd, hello (answers)`

After the Lazarus scene's scripted grief-wander, Floyd rematerialized with no return message: 10 consecutive waits printed only 'Time passes...', yet look then listed the robot, god mode where floyd reported the player's room, and he answered conversation normally. Root cause: HandleWanderingCountdown commits the state mutation (ItemPlacedHere, IsOffWandering=false) BEFORE awaiting GenerateReturnMessage, which is a raw LLM call with no try/catch or empty-check and no canned fallback - unlike OnBeingTalkedTo which already has the catch-with-fallback pattern. Same-session evidence of transient generation failures (502; floyd,go-north no-effect during replay, fine on retry) makes this a real failure mode, not hypothetical.

## AB-109 [MEDIUM] put good in cube: residual of #538 that PR #540 did not close - Bedistor lacks the bare noun 'good'  · _filed#550_

- game `planetfall` · area `Course Control` · category `parser-noun-gap` · target_sha `6257324`
- command: `put good in cube`

'put good in cube' (the exact phrasing in the Planetfall walkthrough spine step 262, and one of the commands listed in issue #538) returns the noGeneratedResponses sentinel ALONE in prod - 2/2 attempts - i.e. it reaches no engine handler and a real player gets narrator invention instead of the action. This is NOT a preposition drop, so PR #540's ParsingHelper preposition-recovery does not cover it: the qualified form 'put good bedistor in cube' works first try ('Done. The warning lights go out and another light goes on.', score 42->48), proving the 'in' path and the multi-noun routing are healthy. The cause is a noun-list asymmetry between the two sibling bedistors: Planetfall/Item/Lawanda/FusedBedistor.cs:7 includes the bare adjective 'fused' (so 'take fused with pliers' resolves, verified live), but Planetfall/Item/Kalamontee/Mech/Bedistor.cs:19 lists 'good ninety-ohm bedistor','bedistor','ninety-ohm bedistor','good bedistor','ninety-ohm','90-ohm bedistor','90-ohm' with NO bare 'good'. Suggested fix: add 'good' to Bedistor.NounsForMatching, mirroring FusedBedistor. Note the display-name trap from PR #542 does not apply - 'good' is shorter than the existing longest noun. TDD: assert 'put good in cube' completes the swap, red before / green after.

## AB-111 [MEDIUM] Comm Room 'pour fluid into hole' ignores flask possession/scope (global GetItem<Flask>()) -- solves or permanently destroys the 6-point coolant puzzle with the flask rooms away  · _filed#547_

- game `planetfall` · area `Comm Room (coolant send console)` · category `take-drop-scope` · target_sha `6d85ba6`
- command: `drop flask in Tower Core; NE; pour fluid into hole -> puzzle advances black->gray, remote flask drained`

CommRoom.RespondToMultiNounInteraction (Planetfall/Location/Kalamontee/Tower/CommRoom.cs:38-52) matches the verb/noun pair then reads GetItem<Flask>().LiquidColor at :48 and mutates it in PourLiquid at :56-57, with no possession/room/scope check anywhere on the path. LocationBase.GetItem<T>() (GameEngine/Location/LocationBase.cs:459-462) is a bare passthrough to the static Repository.GetItem<T>() (GameEngine/Repository.cs:49), a type-keyed singleton lookup with no location semantics. Proof the omission is unintentional: the sibling handler for the same item in the same subsystem guards possession TWICE before mutating -- MachineShop.cs:36-44 (flask.IsHereButNotInInventory(context) -> 'You don't have the flask. '; !context.IsCarrying<Flask>() -> NoNounMatchInteractionResult). SECOND DEFECT, same file, folded into the same issue at user request: CriticalDescription (CommRoom.cs:31-35) omits the funnel-hole sentence that FixedDescription (:10-13) and BrokenDescription (:25-29) both include, so after a shutdown the hole vanishes from the room description while PourLiquid still answers commands aimed at it. Why CI is green: every existing pour test in Planetfall.Tests/CommRoomAndMachineRoomTests.cs calls Take<Flask>() first (PourLiquid_Black :444, PourLiquid_Red :463, PourLiquid_Gray :482), so the not-carrying path is never exercised. FILED as arsindelve/zorkai#547. Full issue body also preserved verbatim at coverage/issues/AB-107-commroom-flask-scope.md.

## AB-112 [MEDIUM] Floyd companion Lambda was down (OpenAI Assistants API sunset) -- misdiagnosed by this finding as an engine/router regression; both the real outage and the misdiagnosis are now resolved  · _resolved#562_

- game `planetfall` · area `Repair Room + Systems Corridor West (Floyd companion-command router, global)` · category `npc-conversation` · target_sha `unknown`
- command: `floyd, take board (Repair Room, Floyd present) -> no effect; floyd, wait / floyd, hello (Systems Corridor West, unrelated room) -> no effect`

CORRECTED 2026-09-07: the original diagnosis in this finding ("total regression of the companion-command router" in this repo's engine code) was wrong. Per zorkai#562's own investigation (maintainer comments 02:13Z and 13:25Z): the real cause was the Floyd companion Lambda running entirely on OpenAI's Assistants API, which OpenAI hard-sunset on 2026-08-26 -- every call returned a 404-wrapped error. This repo's ChatWithCompanion.AskCompanionAsync did not inspect the Lambda's inner statusCode and threw a NullReferenceException on the missing Results body, which Floyd.OnBeingTalkedTo's catch block (Floyd.cs:257) turned into the misleading in-character line 'Floyd tilts his head... doesn't seem to understand' -- read at the time as narrator hallucination masking an engine bug, when it was actually masking a real upstream outage. BOTH are fixed: the Lambda migrated to Chat Completions (arsindelve/Floyd#12, deployed 2026-09-07), and this repo surfaces the Lambda's own error instead of masking it as an NRE (zorkai#564, merged). Separately, this session compounded the error with a follow-up 'third confirmation' comment on #562 (posted after the fix was already deployed and the issue closed) that misread narrator-OFF 'no effect' results as evidence -- that is not a valid signal: ConversationHandler.cs:69 deliberately returns null for a present talkable NPC when generation is disabled (the #182 kill-switch), so narrator-off can never demonstrate whether Floyd's Lambda-backed conversation works. The maintainer corrected this with actual CloudWatch logs for the exact session window, showing 36 narrator-ON floyd commands all answered correctly and only the 2 narrator-OFF calls returning 'no effect'. Independently re-verified live after this correction, in the same run, in Repair Room, narrator ON: 'floyd, go north' -> canonical 'Floyd squeezes through the opening... Just a shiny fromitz board' text; 'floyd, take board' -> 'fromitz board' actually present in the structured inventory envelope afterward. The mechanic works end-to-end. Left as a medium-severity record of the real (now-fixed) Lambda outage window (~2026-08-26 to 2026-09-07), not as an open engine defect -- do not re-probe or re-file this as 'floyd commands broken' without testing with the narrator ON specifically, per the maintainer's documented test protocol on #562.

## AB-117 [MEDIUM] 'take <scenery>' bypasses scenery entirely and gets invented narrator prose, while 'get <same noun>' returns the authored refusal -- every SceneryItem.CannotBeTakenReason in every game is reachable only by phrasing luck  · _filed#577_

- game `stationfall` · area `Deck Twelve` · category `take-drop-scope` · target_sha `3aa201c`
- command: `take wall (Stationfall, Deck Twelve) -> narrator invention; get wall -> 'The bulkheads are structural, and you are not.'`

Root cause: the two phrasings land in different intent classes and only one of them ever sees scenery. When the prod parser emits a TakeIntent, GameEngine/GameEngine.cs:935 routes it to TakeOrDropInteractionProcessor.Process(TakeIntent) (GameEngine/Item/ItemProcessor/TakeOrDropInteractionProcessor.cs:66-78), which resolves against real items only; on null/NoNounMatch it hands the turn to the narrator via the TakeSomethingThatIsNotPortable request (:72-76). It never consults the location's Scenery or the game's GlobalScenery. When the parser instead emits a SimpleIntent (verb 'get'), SimpleInteractionEngine reaches LocationBase.RespondToSimpleInteraction, whose scenery branch (GameEngine/Location/LocationBase.cs:352-361) matches the noun and returns SceneryItem.CannotBeTakenReason. So the authored refusal string exists and is correct -- it is simply unreachable through the canonical verb. Confirmed engine-wide, not Stationfall-specific: Zork North of House 'get house' -> 'You can'\''t take a house with you.' but 'take house' -> falls through. This is pre-existing (the scenery take branch dates to zorkai#315), NOT a 2.10.0 regression -- but 2.10.0's whole thesis (#563) is that an improvised answer is indistinguishable from a real one and therefore worse than nothing, and it authored seven new global CannotBeTakenReason strings that a player typing the canonical 'take' never sees. The improvisation is actively wrong on the game's own facts: narrator ON, 'take wall' on Deck Twelve of the Duffy (pre-launch, aboard a ship) -> 'Ah yes, because nothing says "well-prepared Lieutenant" quite like lugging a space station wall onto your ship.' -- it invents a space station the player has not reached and promotes an Ensign Seventh Class (the game'\''s own 'examine me' text) to Lieutenant. 'take ceiling' and 'take air' improvise likewise. Note 'push wall' returning the quiet sentinel is BY DESIGN (scenery + unsupported verb -> NoVerbMatchInteractionResult -> GetGeneratedNoMatchingVerbResponse, a deliberately narrator-phrased 'you can'\''t do that to it'), so it is not part of this finding. Suggested fix: have the TakeIntent path fall back to the location/global scenery lookup before handing off to the narrator (or reroute a take whose noun matches no item but does match scenery through the SimpleIntent path), so CannotBeTakenReason answers for take/get/grab/pick up alike. TDD: assert 'take wall' and 'take house' return the authored reason with the real parser'\''s TakeIntent shape, which the deterministic test parser cannot currently catch because it emits SimpleIntent for these.

## AB-119 [MEDIUM] 2.11.0 did not fix 'enter door' in prod: still 'You cannot go that way.' (PR #573 / issue #551)  · _fixed#582_

- game `planetfall` · area `Elevator Lobby` · category `parser-routing` · target_sha `3aa201c`
- command: `enter door`

PR #573's player-facing table promises 'enter door' in the Planetfall Elevator Lobby now answers 'Do you mean...?' instead of refusing. On prod running 2.11.0 it still returns the verbatim #551 symptom 'You cannot go that way.' in 14/14 trials across two rooms and both narrator modes. The MIRRORED half of the same PR does work: 'exit door' produced the exact promised question in the same room, so the MoveEngine.TryBoardTheNamedObject routing is deployed and reachable - only the Direction.In side never fires. Decisive discriminator: in the Upper Elevator, which has exactly ONE matching door in scope and no In exit, 'enter door' still refused 3/3 - so this is not the two-door disambiguation, the enter path never reaches EnterSubLocationEngine at all (an unambiguous single door would have been rerouted through DoorReroute, or at worst answered 'You can't enter that.'). Since MoveEngine's In and Out branches share one code path, the asymmetry most likely lives in what the live parser emits for 'enter door' (direction/noun tags) versus 'exit door'. PR #573's four tests hard-code the tagged completion in LiveParserShapeTests, so a live-shape mismatch is exactly the fixture blind spot the PR itself calls out and would be invisible to the suite.

## AB-122 [MEDIUM] 2.12.0 fixed zorkai#580 but 'enter door' still only asks half the time (PR #582)  · _filed#584_

- game `planetfall` · area `Elevator Lobby` · category `parser-routing` · target_sha `0772234`
- command: `enter door`

PR #582 (fix for the issue AdventureBreaker filed as zorkai#580) is LIVE and genuinely effective: the 2.11.0 symptom 'You cannot go that way.' is now GONE, 0/14, and the decisive single-door case is a clean 5/5 - 'enter door' in the Upper Elevator walks through, where 2.11.0 refused 3/3. But the headline row is still nondeterministic: in the two-door Elevator Lobby the promised 'Do you mean...' question appears only 7/14. The other 7 split three ways: 4 SILENTLY TRAVERSE to the Upper Elevator - the exact behaviour issue #532 was filed to eliminate, and a wrong-door risk for a player who meant the lower elevator - 2 return 'You can't get there from here.' and 1 the no-handler sentinel. The 'You can't get there from here.' outcome matters for root cause: PR #582's own elimination table uses that message to RULE OUT the unresolved-direction hypothesis, so observing it in prod proves there is a second live parser shape where the direction does NOT resolve to In/Out and the command goes to destination navigation instead. #582's recovery only covers the shape where the direction resolves and the noun is dropped, so it cannot help that one. 'exit door' improved from 1/5 asking on 2.11.0 to 4/5 here. Suggest capturing the raw completions for 'enter door' across repeated prod turns - PR #581 shipped exactly the ParsedIntent/TerminalPath logging in the same release that would name each shape directly.

## AB-129 [MEDIUM] Narrator ignores the #606 turn history: the no-effect prompt's 'no such object here' rule and no-meta stance override it; 'no' to the limerick still misses  · _filed#609_

- game `planetfall` · area `Brig` · category `narrator-context` · target_sha `ab8008a`
- command: `read the graffiti; no`

History reaches the model (GameEngine.cs:1132-1139, :239, :813; tested in LoggingAndHistoryTests.cs:556-559 and OpenAIClientBehaviorTests.cs:54-55), but NullIntent -> ProcessNullIntent (GameEngine.cs:1058-1061) -> CommandHasNoEffectOperationRequest opens with 'no such object can be found here' for anything not in the room, treats input as an action, and ends with NoInventionGuard ('add no new information', Request.cs:10-13), at DeflectionTemperature 0.4. The history system message (ChatGPTClient.cs:69-79) is newest-first and unnumbered. The Secrets Manager prompt appears to wave off meta questions. Recall fails for player input, engine output and the narrator's own output alike, so the split is not input vs output.

## AB-131 [MEDIUM] 'What item are you referring to?' swallows the next command: 'take it' then 'examine the sword' takes the sword  · _filed#633_

- game `zork` · area `Living Room` · category `parser` · target_sha `650a71c`
- command: `take it; examine the sword`

3/3 on prod; 'examine rug' tries to lift the rug. ItProcessor.cs:33-55 substitutes the whole reply for 'it' in the pending command. #624 fixed the sibling 'Do you mean' question only; #621 added a second route to this one (GameEngine.cs:733 AskWhich). Real answers still work 2/2.

## AB-001 [LOW] Narrator invents a paint-splattered broom not present in the room  · _fixed#234_

- game `zork` · area `Studio` · category `narrator-hallucination` · target_sha `c31e9ec`
- command: `examine the wizard standing in the corner`

Fixed in PR #234 (merged): deflection prompts now forbid inventing objects + lower temperature.

## AB-004 [LOW] Intermittent HTTP 500 (no body) on complex NL input — not reliably reproducible  · _open_

- game `zork` · area `MECH:get-post-parity` · category `get-post-parity` · target_sha `c31e9ec`
- command: `ask the dead spirits who the game designer is and what year it is`

3 transient 500s, not reproducible in 9 later trials. Recommend CloudWatch log review.

## AB-005 [LOW] Structured response leaks exits + action chips in the dark  · _filed#238_

- game `zork` · area `Cellar` · category `light-dark` · target_sha `c31e9ec`
- command: `turn off lantern; look`

Filed zork#238 (open). ItIsDarkHere gates prose but not GameResponse.Exits / GetAvailableActionsInLocation.

## AB-006 [LOW] Shuttle decel-to-stop prints contradictory 'stop' + 'continues to move (0)' and advances a tunnel position  · _open_

- game `planetfall` · area `MECH:shuttle-alfie-betty` · category `puzzle-step` · target_sha `c31e9ec`
- command: `pull lever (speed 5 -> 0 mid-tunnel)`

ShuttleControl.Act: 'if (Speed != 0 || SpeedChanged) Move()'. On the turn deceleration brings Speed to 0 (ChangeSpeed sets SpeedChanged=true then returns 'The shuttle car comes to a stop...'), Move() still runs (SpeedChanged true), prints 'The shuttle car continues to move. The display blinks, and now reads 0.' and does TunnelPosition++. Same turn shows both stop and continue-move, and advances one position while display reads 0. Confirmed in origin/main c31e9ec (lines 174/271-274/296). Pending user confirm on intended decel-to-stop behavior.

## AB-011 [LOW] GET rehydrate returns previousLocationName=null (POST returns it)  · _filed#250_

- game `zork` · area `MECH:get-post-parity` · category `get-post-parity` · target_sha `8175684`
- command: `POST move E -> prev='Behind House'; GET -> prev=null`

PreviousLocationName is a GameEngine field (private set, set during a turn at GameEngine.cs:257), not on Context, so RestoreGame doesn't restore it and the no-turn GET path returns null. lastMovementDirection (=>Context) is fine. Same family as #230/#238. Confirmed prod 8175684. Filed zork#250.

## AB-012 [LOW] Library computer terminal processes keypresses while turned off (menu navigates with screen dark)  · _filed#252_

- game `planetfall` · area `MECH:computer-terminal` · category `puzzle-step` · target_sha `8175684`
- command: `terminal off; type 1 -> MenuState MainMenu->HistoryMenu (IsOn still false)`

ProcessKeyPress + both RespondTo* entry points have no IsOn guard, unlike Examination/ReadDescription. Verified by object inspection. Diary (15-page read/advance/rewind) and spool reader (insert/read green&red/already-a-spool/doesn't-fit) are clean. Deployed main 8175684. Filed zork#252.

## AB-013 [LOW] Floyd activation points re-awarded each turn during wake-up countdown  · _filed#254_

- game `planetfall` · area `RobotShop / Floyd (power activation scoring)` · category `puzzle-step` · target_sha `unknown`
- command: `activate floyd; activate floyd; activate floyd (at RobotShop)`

Turning Floyd on is worth 2 points once, but the award was guarded on HasEverBeenOn, which only flips when Floyd finishes his 3-turn wake-up countdown. Each repeated 'activate floyd' during the countdown re-awarded +2 (score 2->4->6), letting a player farm +4. Fixed with a dedicated one-shot HasAwardedActivationPoints flag.

## AB-017 [LOW] Narrator breaks Infocom character on failed actions (anachronistic/meta, invents 'Podthat')  · _open_

- game `planetfall` · area `Reactor Lobby / Brig (narrator character-break)` · category `character-break` · target_sha `unknown`
- command: `enter pod (Reactor Lobby); press red button (Brig)`

The AI narrator (product promise: 'never breaks character') produces anachronistic, fourth-wall/meta responses for failed actions instead of the terse 1983 Infocom register. 'enter pod' at Reactor Lobby (no pod present) yields: 'trying to teleport are we? your sci-fi wizardry is malfunctioning', and on repeats invents a capitalized fictional object 'the mysterious and elusive Podthat' / 'the mythical Podthat'. 'press red button' in the Brig yields 'as much effect as a space heater on a sun'. A period-correct engine would say e.g. 'I do not see any pod here.'

## AB-021 [LOW] 'show printout to floyd' should set Floyd's computer concern (gates bio-lab foray) - missing in C#  · _open_

- game `planetfall` · area `Lawanda / Floyd computer concern (bio-lab foray gate)` · category `puzzle-step` · target_sha `unknown`
- command: `show printout to floyd`

ZIL gates Floyd's offer to fetch the mini-card (the bio-lab sacrifice) on COMPUTER-FLAG (comptwo.zil:1751-1758). COMPUTER-FLAG is set by COMPUTER-ACTION (comptwo.zil:1514, Floyd's 'Uh oh. Computer is broken' line) from TWO triggers: (1) Floyd present in the Computer Room (compone.zil:2291-2293) and (2) 'show printout to floyd' (compone.zil:2024-2026, SHOW verb on PRINT-OUT). The C# only implements trigger (1) - FloydHasExpressedConcern is set solely in ComputerRoom.cs:64. The printout IS modeled (ComputerOutput, nouns output/computer output/printout), but showing it to Floyd does nothing, so a player using the original's show-printout path can't unlock the foray. Primary room-visit gate is faithful.

## AB-028 [LOW] Intermittent: named direct-address to present ITalkable deflects to narrator (~3%, nondeterministic)  · _open_

- game `planetfall` · area `Reactor Lobby / conversation` · category `conversation-routing` · target_sha `unknown`
- command: `blather, what should i do now`

## AB-029 [LOW] AB-028 filed  · _filed#286_

- game `planetfall` · area `conversation` · category `conversation-routing` · target_sha `unknown`
- command: `blather, what should i do now`

## AB-034 [LOW] Magnet/crevice: 'put magnet IN crevice/crack' rejected; only on/over/beside/next-to work  · _open_

- game `planetfall` · area `Planetfall/Admin Corridor South` · category `parser-preposition` · target_sha `unknown`
- command: `put magnet in crack`

## AB-035 [LOW] Magnet/crevice: 'put magnet IN crevice/crack' rejected; only on/over/beside/next-to work  · _open_

- game `planetfall` · area `Planetfall/Admin Corridor South` · category `parser-preposition` · target_sha `unknown`
- command: `put magnet in crack`

## AB-038 [LOW] Rift: 'place ladder across rift' when it already spans re-narrates success and re-adds the ladder to Admin Corridor North  · _open_

- game `planetfall` · area `Admin Corridor` · category `state-integrity` · target_sha `unknown`
- command: `place ladder across rift (when already spanning)`

AdminCorridor.cs RespondToMultiNounInteraction has no 'already spans the rift' guard (ZIL compone.zil:699 checks LADDER-FLAG first). Placing the ladder again when IsAcrossRift==true re-runs the extended branch: prints the success message again AND calls GetLocation<AdminCorridorNorth>().Items.Add(ladder) a second time, duplicating the ladder in that room's Items list. ZIL says 'The ladder already spans the rift.'

## AB-045 [LOW] Narrator falsely denies existence of keyboard in Miniaturization Booth (scenery-noun false-negative pattern)  · _filed#315_

- game `planetfall` · area `MECH:miniaturization` · category `narrator-hallucination` · target_sha `unknown`
- command: `examine keyboard`

Room description says 'a keyboard with numeric keys' is there. Narrator says 'the legendary invisible keyboard—often mistaken for air. Keep searching, Ensign.' Engine has no examine handler (quiet=no effect); narrator generates false-absent response instead of neutral scenery description.

## AB-053 [LOW] Examining Achilles' body gives generic "nothing special" fallback despite Floyd's emotional backstory moment  · _filed#367_

- game `planetfall` · area `Repair Room / Achilles corpse (BrokenRobot)` · category `examine-scenery` · target_sha `unknown`
- command: `N into Repair Room (Achilles reveal fires); examine damaged robot`

BrokenRobot.cs (the Achilles corpse in Repair Room) implements NeverPickedUpDescription/GenericDescription (used for room-listing text) but does NOT implement ICanBeExamined at all, so 'examine damaged robot' / 'examine robot' / 'examine broken robot' falls through to the engine's generic default ('There is nothing special about the damaged robot.'). This is jarring because entering the room triggers Floyd's own scripted reaction (RepairRoom.cs's Act(), same pattern family as Infirmary's Lazarus scene) where he narrates a specific, named, emotionally-loaded backstory: 'That's Achilles. He was in charge of repairing machinery. He repaired Floyd once... Looks like he fell down the stairs... A Planner-person once told me that's why they named him Achilles.' A player who examines the very corpse Floyd just eulogized gets a completely generic non-answer instead of anything acknowledging what Floyd just said (limping foot, repair role, etc). Confirmed live on prod immediately after the Achilles reveal fired correctly.

## AB-060 [LOW] Empty microfilm reader falsely says 'already a spool' when putting an oversized non-spool item (put checks room before type)  · _filed#417_

- game `planetfall` · area `Library` · category `container` · target_sha `68f90e8`
- command: `put brush in reader`

With the microfilm reader EMPTY, 'put brush in reader' returns 'There's already a spool in the reader.' (false; brush not consumed). PutProcessor.cs:63-67 checks HaveRoomForItem (size) before the type check; SpoolReader SpaceForItems=1 (SpoolReader.cs:12), HaveRoomForItem=Items.Sum(Size)+item.Size<=SpaceForItems (ContainerBase.cs:107), so an oversized non-spool fails the size check even when empty and emits SpoolReader.NoRoomMessage (SpoolReader.cs:39) which hardcodes occupancy. Smaller non-spools (diary/chronometer) correctly get 'It doesn't fit in the circular opening.' Fix: type-check before room-check in PutProcessor. Also observed (NOT filed - could not root-cause): 'read reader' on empty reader falls to narrator while 'read screen'/'examine reader' say 'The screen is blank.'

## AB-063 [LOW] Kitchen dispenser: 'put canteen under spout' not handled (only 'put canteen in niche' works)  · _filed#424_

- game `planetfall` · area `Kitchen` · category `parser-pronoun` · target_sha `68f90e8`
- command: `put canteen under spout`

Kitchen food dispenser accepts 'put canteen in niche' but not 'put canteen under spout' (room says 'octagonal niche beneath a spout'; Machine Shop dispenser supports 'put flask under spout'). KitchenMachine.cs has 'spout' absent from NounsForMatching and a '// TODO: put canteen under spout' marker (line 63).

## AB-066 [LOW] Padlock 'unlock padlock with key' re-narrates 'springs open' when already unlocked (multi-noun path missing !Locked guard the simple path has)  · _filed#431_

- game `planetfall` · area `Mess Corridor (padlock)` · category `state-guard` · target_sha `unknown`
- command: `unlock padlock with key`

Padlock.cs multi-noun RespondToMultiNounInteraction sets Locked=false unconditionally and returns 'The padlock springs open.' with no !Locked guard (lines 76-81). The simple-interaction path in the same class DOES guard: 'if (!Locked) return The padlock is already open.' (lines 53-54). So identical state (already unlocked) yields different responses by phrasing. Prod-confirmed: 'unlock padlock with key' twice -> both 'springs open'. Floyd comment does not double-fire (CommentOnAction guards).

## AB-067 [LOW] Miniaturization Booth keyboard fires on type/press/push verb alone: 'push slot'/'press wall' hit booth logic instead of the noun  · _filed#433_

- game `planetfall` · area `Miniaturization Booth (Lawanda)` · category `noun-guard` · target_sha `unknown`
- command: `push slot`

MiniaturizationBooth.cs:63-94 gates on MatchVerb(TypeVerbs + press/push/key) with no noun check, so any push/press/type on any noun enters the keyboard block. Not-activated: 'push slot'/'press wall' -> 'Internal computer repair booth not activated.'; activated: non-numeric noun -> 'The keyboard only has numeric keys.', shadowing the room's slot item. Same noun-guard omission class as #430 (Cryo-Elevator button), different room/item. Prod-confirmed.

## AB-068 [LOW] Laser examine hardcodes 'depression contains an old battery' — stale after removing the battery or swapping in the fresh one  · _filed#434_

- game `planetfall` · area `Tool Room (laser)` · category `description-vs-state` · target_sha `unknown`
- command: `examine laser`

Laser.cs:64-68 ExaminationDescription interpolates only the dial Setting; the battery clause 'which contains an old battery' is a constant that ignores Items. Prod-confirmed: examine laser -> 'contains an old battery'; take battery -> 'Taken.' (depression now empty); examine laser -> still 'contains an old battery'. Same staleness after the golden-path old->fresh swap (fresh battery still described as 'old'). Laser is a transparent ContainerBase; firing reads Items.FirstOrDefault but examine never consults it.

## AB-069 [LOW] ProjCon Office description starts with doubled letter 'TThis office looks like a headquarters'  · _filed#435_

- game `planetfall` · area `ProjCon Office (Lawanda)` · category `typo` · target_sha `unknown`
- command: `look`

ProjConOffice.cs:69, AnnouncmentHasBeenMade==false branch of GetContextBasedDescription has literal typo 'TThis office...' (doubled T); the true-branch line 66 correctly reads 'This office...'. Shown on entry/look; ProjCon Office is the only route to the Cryo-Elevator. Prod-confirmed.

## AB-072 [LOW] Mess Hall description hardcodes 'A door to the south is closed' even when the kitchen door is open  · _filed#438_

- game `planetfall` · area `Mess Hall` · category `description-vs-state` · target_sha `unknown`
- command: `look (after sliding kitchen access card)`

MessHall.cs:44-49 GetContextBasedDescription returns a constant string with 'A door to the south is closed.' — never consulting KitchenDoor.IsOpen. Prod-confirmed: slide kitchen access card through slot -> 'The kitchen door quietly slides open.'; look -> 'A door to the south is closed.'; examine kitchen door -> 'The door is open.' (contradiction). Sibling RecArea.cs:61 interpolates Door.IsOpen correctly. (Note: door auto-closes at TurnsOpen==3, so check within window.)

## AB-073 [LOW] Radiation Lab 'look through crack' intermittently (5/8 prod) shows the room instead of the Bio Lab view  · _filed#447_

- game `planetfall` · area `Radiation Lab` · category `parser-pronoun` · target_sha `68f90e8`
- command: `look through crack`

RadiationLab.cs:36 gates the Bio Lab view on Match(LookVerbs,[crack]) && OriginalInput.Contains(through) - the same fragile parse dependence #423 diagnosed for the BioLockEast window and explicitly flagged for RadiationLab.cs:36. Prod (68f90e8) 8-run measurement: 5/8 room (bug), 3/8 view. No fallback: examine/look-at/look-in crack all give 'too small', so the view is intermittently unreachable. origin/main still carries the fragile pattern in both files. Sibling of #423.

## AB-074 [LOW] Escape pod 'sit on <object>' hijacked to 'You're already in the safety web' (SafetyWeb matches verb alone, no noun guard)  · _filed#448_

- game `planetfall` · area `Escape Pod / safety web` · category `verb-only-firing` · target_sha `68f90e8`
- command: `sit on the control panel`

EscapePod.cs:50 (seated) & :53 (standing) MatchVerb([get,rest,sit] / [leave,exit,get]) with NO noun guard; SafetyWeb is a pod Item so its handler runs on every command. Prod 68f90e8: seated in web, 'sit on the control panel' and 'sit on the floor' both return 'You're already in the safety web.' (noun ignored). Contrast 'take brochure'->normal, 'get slime'->generic. Side effect of #376 web-entry fix. Parser masks get-branch; sit-on-X reliably reproduces. Anti-pattern #5. ZIL-independent.

## AB-075 [LOW] Moving-elevator room description hardcodes 'sliding door which is open' while door is closed (contradicts 'door slides shut' same turn)  · _filed#450_

- game `planetfall` · area `Upper/Lower Elevator (ElevatorBase)` · category `hardcoded-description-vs-state` · target_sha `68f90e8`
- command: `press up button; look`

ElevatorBase.cs:162 GetContextBasedDescription hardcodes '...which is open' ignoring GetItem<TDoor>().IsOpen, which Move() (:124) sets false when the car departs. Prod 68f90e8 (Lower Elevator): 'press up button'->'The elevator door slides shut...movement.'; 'look'->'...sliding door to the north which is open.'; 'examine lower elevator door'->'The door is closed.' Contradiction persists ~3 moving turns (reopens at TurnsSinceMoving==4). Affects both cars (shared base). Sibling of #438 (MessHall) / #430; RecArea.cs:61 is the correct interpolated pattern. god-mode used only to reach the car; contradiction is Move()-driven. Anti-pattern #6. ZIL-independent.

## AB-076 [LOW] Shuttle Car Betty cabin says platform doorway is 'south' but the exit is Direction.N (north) — 'go south' fails  · _filed#461_

- game `planetfall` · area `Shuttle Car Betty` · category `hardcoded-description-vs-state` · target_sha `e795f32`
- command: `god mode go lawanda platform; north; south`

ShuttleCabin.cs:17 renders '...platform to the {Exit}'; ShuttleCarBetty.cs:7 Exit='south' but Map:16 wires the platform exit to Direction.N. Prod e795f32: board Betty via 'north' from Lawanda Platform; cabin says 'platform to the south'; 'south'->'You cannot go that way.'; 'north'->Lawanda Platform. Platform maps N->Betty so platform is genuinely south of Betty => description correct, Map direction (N) is the bug (should be Direction.S). Alfie is the consistent control (Exit='north' + Direction.N). Non-Euclidean north-to-board + north-to-leave. Anti-pattern #4. ZIL-independent internal contradiction.

## AB-082 [LOW] Three connector rooms drop first-visit description: BeforeEnterLocation returns transition text without base (VisitCount never increments)  · _filed#473_

- game `planetfall` · area `Kalamontee corridors (Dorm/Junction/Admin)` · category `lifecycle-base-not-called` · target_sha `e795f32`
- command: `god mode go corridor junction; west; look`

DormCorridor.cs:24, CorridorJunction.cs:39, AdminCorridor.cs:45 early-return the walk-transition string without base.BeforeEnterLocation, so VisitCount++ (and OnFirstTimeEnterLocation) never fire; LookProcessor shows the full desc only when VisitCount==1 in Brief (default). Prod e795f32: go corridor junction -> west -> 'You walk down...' + title 'Dorm Corridor' but NO description; 'look' then shows 'wide, east-west hallway'. AdminCorridorNorth.cs:49 does it right (prepend + base). Fix: prepend transition to base return. ZIL-independent.

## AB-083 [LOW] Bio Lock East window reports magnetic-striped card on floor after it is retrieved (missing MINI-CARD guard)  · _filed#477_

- game `planetfall` · area `Bio Lock East (window)` · category `hardcoded-description-vs-state` · target_sha `e795f32`
- command: `examine window`

BioLockEast.cs:28-30 returns the card sentence unconditionally (no state guard). Original globals.zil WINDOW-F guards it on <NOT <FSET? MINI-CARD TOUCHBIT>>, omitting it once the card is taken. Reproduced live on prod e795f32: card confirmed in inventory (read miniaturization card) while window still says it is on the floor. Distinct from #423 (through-parsing). Same class as #438.

## AB-084 [LOW] Lab uniform pocket seeded with 2 items but SpaceForItems=1 (cannot re-insert a removed item)  · _filed#478_

- game `planetfall` · area `Lab Storage (lab uniform pocket)` · category `container-capacity` · target_sha `e795f32`
- command: `put teleportation card in lab pocket`

LabUniformPocket.cs:10 SpaceForItems=>1 but Init (:25-29) seeds TeleportationAccessCard + PieceOfPaper (both size 1). ContainerBase.HaveRoomForItem (:107) size-sum <= 1 rejects the 2nd. ContainerBase default is 2; the =>1 override is the bug (copied from PatrolUniformPocket which seeds 1). ZIL comptwo.zil:1657 original holds both. Reproduced live prod e795f32.

## AB-085 [LOW] Shuttle cabin "station ahead" window view is dead code (gated on unreachable TunnelPosition 190/195; should be 23)  · _filed#479_

- game `planetfall` · area `Shuttle control cabin (window view)` · category `dead-code-threshold` · target_sha `e795f32`
- command: `look (in shuttle control cabin at tunnel position 23)`

ShuttleControl.cs:75-81 OutTheWindow gates the "brightly-lit station ahead" view on TunnelPosition==190 or 195, but TunnelPosition runs 0..24 (EndOfTunnel=24), so it is unreachable. Original globals.zil:1701 DESCRIBE-VIEW shows it at SHUTTLE-COUNTER==23 (moving); the C# landmark table already uses 23. Reproduced live prod e795f32 by driving Alfie to pos 23.

## AB-086 [LOW] Two rival SanfacBase classes split the Sanfacs: A-D lost bathroom/restroom/toilet navigation synonyms, E/F lost the fixtures scenery  · _filed#500_

- game `planetfall` · area `Sanfac A-F (SanfacBase namespace shadowing)` · category `parser-pronoun` · target_sha `b8dc239`
- command: `go to bathroom (from Dorm A) / examine fixtures (at SanFac E)`

Planetfall/Location/Kalamontee/Dorm/SanfacBase.cs:9 declares a second 'SanfacBase' in the same namespace as SanfacA-D, extending LocationWithNoStartingItems instead of Planetfall.Location.SanfacBase:10. C# binds the nearer type, so A-D never inherit NounsForMatching=[bathroom,restroom,washroom,toilet] (issue #268) and E/F never inherit the fixtures SceneryItem (issue #315). Complementary halves, one root cause.

## AB-087 [LOW] Rec Area description keeps reporting the combination dial after the conference door is open (original drops that clause once open)  · _filed#501_

- game `planetfall` · area `Rec Area (conference door dial)` · category `examine-scenery` · target_sha `b8dc239`
- command: `set dial to <code> ; look`

Planetfall/Location/Kalamontee/RecArea.cs:59-63 interpolates the door open/closed word conditionally but concatenates 'A dial on the door is currently set to {Door.Code}.' outside the conditional. ZIL compone.zil:214-226 puts the dial clause inside the closed (T) branch only. Same family as #438 but the earlier fix would not catch it - the door word is already correct, the clause boundary is wrong.

## AB-090 [LOW] examine machine never mentions the canteen resting in the niche; contradicts the room listing in the same turn  · _filed#504_

- game `planetfall` · area `Kitchen (dispenser unit)` · category `examine-scenery` · target_sha `b8dc239`
- command: `put canteen in niche ; look ; examine machine`

Planetfall/Item/Kalamontee/KitchenMachine.cs:15-17 ExaminationDescription is a plain constant with no reference to Items, while GenericDescription (:19-22) interpolates them correctly - so 'look' reports the canteen and 'examine machine' does not. IsTransparent=true is set, and 'look in niche'/'examine niche' route to the same constant, so no phrasing reveals the contents. Same family as #438.

## AB-093 [LOW] Installing shiny fromitz board prints 'The card clicks neatly into the socket.' twice — shiny branch re-appends the base sentence  · _filed#513_

- game `planetfall` · area `Planetary Defense (MECH:reactor-fromitz)` · category `puzzle-step` · target_sha `189edc2`
- command: `god mode go planetary defense; open panel; take second fromitz board; god mode take shiny; put shiny fromitz board in panel`

Prod returns 'The card clicks neatly into the socket. The card clicks neatly into the socket. The warning lights stop flashing.' on the scored solve step (+6, score 0->6). ZIL calls PUT-BOARD once then appends only the warning-lights clause. Sibling LargeMetalCube.ItemPlacedHereResult does it correctly.

## AB-094 [LOW] look in bottle prints the label instead of contents — full and empty bottle give identical output (ExaminationDescription => ReadDescription)  · _filed#514_

- game `planetfall` · area `Infirmary (medicine bottle)` · category `container` · target_sha `189edc2`
- command: `god mode go infirmary; take bottle; open bottle; look in bottle; drink medicine; look in bottle; i`

look in/look inside bottle returns the label both before and after drinking; 'i' proves the bottle is empty. Control: 'look in cube' correctly lists contents, so look-in works engine-wide. NOTE: 'examine bottle' returning the label IS faithful (V-EXAMINE prefers P?TEXT); only the look-in route diverges.

## AB-097 [LOW] Teleporting leaves booth-floor items behind: BoothBase.Go<T> moves only player+Floyd; ZIL TELEPORT does <ROB ,HERE .BOOTH>  · _filed#520_

- game `planetfall` · area `Teleportation booths (MECH:booth-teleport)` · category `take-drop-scope` · target_sha `42fbf0d`
- command: `god mode take teleportation; god mode go booth 1; push beige button; drop brush; slide teleportation card through slot; push brown button; look`

Brush dropped in Booth 2 stays there after teleporting to Booth 1 (actions@loc shows only the slot). Booth 3 is in Lawanda vs Booths 1/2 in Kalamontee, so items can be stranded across the shuttle. Also noted in issue: stray backslash-n mid-sentence in BoothOne.cs:25 and BoothTwo.cs:20 renders as a line break on prod.

## AB-110 [LOW] PR #534's 'enter door -> Do you mean...?' row does not reproduce in prod: live parser routes bare 'enter door' to a move intent  · _filed#551_

- game `planetfall` · area `Elevator Lobby` · category `parser-routing` · target_sha `6257324`
- command: `enter door`

PR #534's player-facing table promises that in the Elevator Lobby 'enter door' (two doors in scope) answers 'Do you mean...?' instead of silently picking one. In prod it answers MoveEngine's 'You cannot go that way.' - same under quiet and narrator-ON, and 'enter the door' behaves identically. The NounDisambiguator fix itself IS deployed and working: 'examine door' and 'go through door' both return 'Do you mean the lower elevator door or the upper elevator door?', and both lobby doors carry the bare noun 'door' (UpperElevatorLobbyDoor.cs:11, LowerElevatorLobbyDoor.cs:11), so the check would fire if it were reached. The command simply never reaches EnterSubLocationEngine - the live AI parser buckets bare 'enter door' as movement. This is the TestParser fixture blind spot PR #540 documents: PR #534 added 'enter blue door'/'enter red door' to base-mappings.json but not bare 'enter door', so the unit test proves the engine wiring, not the live routing. Severity low: the harmful half of #532 is genuinely fixed (it no longer silently walks the player into the wrong elevator); the shortfall is only that it refuses rather than asking. 'enter blue door' and 'enter red door' both work correctly.

## AB-121 [LOW] 'pick up house' alone misses the scenery take path that every sibling verb reaches (PR #579 / issue #577)  · _filed#585_

- game `zork` · area `North of House` · category `parser-shape` · target_sha `0772234`
- command: `pick up house`

PR #579 claims take/get/grab/pick up/hold/acquire/snatch/carry all return the same authored scenery reason. In prod 2.12.0 the exact string 'pick up house' returns the no-handler sentinel 5/5 deterministically, while every sibling verb on the same noun returns the authored refusal. The verb is not the problem and the noun is not the problem: 'pick up boards' works 2/2 in the same room, 'pick up mailbox' works on the real item at West of House, and adding an adjective repairs it - 'pick up colonial' and 'pick up colonial house' both return the authored refusal. So only the exact two-word-verb plus bare-noun pairing misroutes. Same class as issue #580: the PR's guard tests drive TakeIntent with the noun set directly, so a live-parser shape mismatch for one phrasing is invisible to the suite. Worth a raw completion capture before any engine change.

## AB-124 [LOW] Planetfall: the GET intro shows a chronometer time that is never saved, so the first move can turn the clock backwards  · _filed#608_

- game `planetfall` · area `Deck Nine` · category `get-post-parity` · target_sha `ab8008a`
- command: `GET /Planetfall?sessionId=<new> then POST wait`

Chronometer() rolls Random.Next(4500,4700) on every engine build (Chronometer.cs:44-47). GET Index on a new session returns that engine's time but never calls WriteSession (PlanetfallController.cs:161-173); the first POST builds another engine with a new roll and saves that one (:85-100). The /hint action already saves the opening state for a turn-zero player (:57-72). The original seeds INTERNAL-MOVES once in GO (misc.zil:84-89) and only adds after that (misc.zil:248). The live planetfall.ai status bar shows time, so new players see a fake value. Pre-existing, found during the 3.2.1 smoke test.

## AB-127 [LOW] 'climb down' from Up A Tree prints the jump line instead of a plain descent  · _open_

- game `zork` · area `Up A Tree` · category `movement` · target_sha `ab8008a`
- command: `climb down`

UpATree.cs:117-121 lists 'climb down' in descentPhrases next to jump/leap, so it prints 'In a feat of unaccustomed daring, you manage to land on your feet without killing yourself.' before the Forest Path description. In the original, CLIMB DOWN is V-CLIMB-DOWN -> V-CLIMB-UP P?DOWN, a plain walk down (gverbs.zil:279); that line is only in V-LEAP's UP-A-TREE branch (gverbs.zil:832-837). Pre-existing, found during the 3.2.1 smoke test. Ledger only (user's choice), not filed.

## AB-130 [LOW] Regression in 3.4.0: after a 'Do you mean' question, take adds a false 'nothing of the sort is here' (PR #624)  · _filed#632_

- game `planetfall` · area `Deck Nine` · category `take-drop` · target_sha `650a71c`
- command: `drop it; take the card`

8/12 on prod after the Deck Nine question, 0/3 after an ordinary reply, 0/4 after Zork's lantern question. TakeDropSelector.cs:89 asks Jev for something unknown with game_response=LastResponse in the state (:103); that question alone scores 0.40-0.64 with the question text vs 0.01 without, threshold 0.5. The right object is taken.

## AB-016 [INFO] UNREPRODUCED: harness session showed moves reset 11->0 (Deck Nine) after 'drop brush'  · _open_

- game `planetfall` · area `Gangway / session-state durability (prod)` · category `other` · target_sha `unknown`
- command: `drop brush (after a session that ate multiple 500s)`

During a prodplay session that had absorbed several HTTP 500s, a 'drop brush' turn at Gangway came back as a fresh game (Deck Nine, moves=0). Could NOT reproduce in controlled fresh sessions: drop brush alone -> 'Dropped' clean; firing the 500 mid-session did NOT corrupt/reset state. Logging as an unreproduced anomaly to watch; NOT filing a GH issue without a deterministic repro.

## AB-022 [INFO] Testing limitation: god-mode 'go' bypasses BeforeEnterLocation (no actor registration / Floyd follow); unstable during intro  · _open_

- game `planetfall` · area `God mode / actor registration (testing affordance)` · category `other` · target_sha `unknown`
- command: `god mode go bio lock east; wait (no state machine)`

GodModeProcessor.Go just sets context.CurrentLocation; it never calls BeforeEnterLocation, so the destination's ITurnBasedActor isn't registered and Floyd is not moved. Actor-driven sequences can't be reached by teleport alone: BioLockEast's sacrifice state machine never runs and ComputerRoom never sets FloydHasExpressedConcern. Also, teleporting during the unfinished Feinstein intro is unstable - the explosion timer is still queued and snaps the player back toward Deck Nine (also corrupts a save taken in that state). Fromitz works via teleport because it's driven by Floyd conversation metadata, not a location actor. Reliable prod path for the sacrifice = narrator-on walkthrough replay (survival off). Possible affordance: have god-mode 'go' run BeforeEnterLocation/actor registration + bring followers.

## AB-030 [INFO] 1.6.4 verified in prod: #286 (no-comma NPC address) + #284 (nameless speech routing) FIXED  · _filed#286_

- game `zork` · area `Planetfall/ConversationHandler` · category `regression-verify` · target_sha `unknown`

## AB-031 [INFO] 1.6.4 verified: #285 egg force-open with weapon (prod) + #281 Stream rooms (white-box)  · _filed#285_

- game `zork` · area `ZorkOne/Reservoir+egg` · category `regression-verify` · target_sha `unknown`

## AB-102 [INFO] 2.0.6 prod smoke test: 12 of 13 gameplay items verified, no regressions  · _open_

- game `planetfall` · area `release 2.0.6` · category `release-verification` · target_sha `unknown`

Verified live in prod after deploy run 30472333699 (release/completed/success/2.0.6). PASS: #487 dark-room grue text unchanged (Zork Attic); #506 Rec Area dial clause dropped when the conference door is open (combination 419) + 'That's what the dial is set to now!' no-op branch; #507 all six sanfacs get both navigation synonyms and fixtures/toilet scenery (A and E checked); #508 take/drop no longer silently acts on an unnamed item (Zork: 'drop xyzzy' with only the leaflet held, 'take xyzzy' at West of House; Planetfall: 'take medicine' no longer grabs the room's lone item); #509 kitchen dispenser examine/look-in reports the canteen in the niche; #510 elevator lobby door wording agrees with examine and passability in every reachable state, call button recalls the car; #511 possession gates are container-aware (pocketed steel key unlocks the padlock; pocketed kitchen card slides, with the implicit take); #515 'The card clicks neatly into the socket.' printed exactly once, score 48; #516 medicine bottle look-in/examine lists contents, label preserved on read/examine-label; #518 Lab Office describes 'An open door to the west' once opened; #524 Helipad answers vehicle/rotor blades/fence/staircase and 'enter vehicle' boards; #525 booth contents and Floyd travel with the player, 'press three' works in Booth 2, stray line breaks gone; #530 Reactor Elevator states its door once and 'exit door' resolves. PARTIAL: #526 SPECK object is ported and resolves under speck/impurity/blue boulder (the reported failure is gone) but the two-shot solve text was not observed. NOT GAMEPLAY-TESTABLE: #496 #497 #498 #499 #507-refactor-only-parts #527.

## AB-108 [INFO] 2.0.8 prod smoke test: all 5 shipped items verified, no regression  · _open_

- game `planetfall` · area `MECH:release-test` · category `release-verification` · target_sha `6257324`
- command: `see detail`

Release 2.0.8 (deploy run 32386193364, release/completed/success) smoke-tested live in prod. PR#542 pod names: 'open escape pod' and 'open pod bulkhead' both resolve to BulkheadDoor and return its own refusal ('Why open the door to the emergency escape pod if there's no emergency?'); 'examine escape pod' answers 'There is nothing special about the escape pod bulkhead.' 8/8, and the envelope's actions@loc reads 'escape pod bulkhead' (not the old 'narrow emergency bulkhead' display name). PR#544 bulkhead seal: at the crash-shut turn Deck Nine exits go ['Up','E','W','In'] -> ['W','In'] and both 'up' and 'east' return 'The emergency bulkhead is closed.' with the player still on Deck Nine. PR#534 elevator doors: Elevator Lobby now shows two distinct door objects, 'examine door' and 'go through door' both ask 'Do you mean the lower elevator door or the upper elevator door?', 'enter blue door'/'enter red door' walk into the correct car, and Tower Core / Waiting Area each resolve their own 'elevator door' and report the shaft state from that end (before the fix nothing resolved there). PR#540 parser: every prepositional multi-noun shape succeeded under the real prod parser - put magnet on crevice, unlock padlock with key, put flask under spout x2, slide <upper|lower|kitchen|shuttle|teleportation> access card through slot x12, pour fluid into hole, take fused with pliers, put good bedistor in cube - plus the bare-numeral 'press 2'/'press 3' teleports. PR#528 Floyd idle chatter: 340 idle turns, 18 distinct idle lines, ZERO question marks and no player-directed questions; AI lines are declarative ('Floyd wonders where the people went').

## AB-114 [INFO] VERIFIED in 2.10.0 prod: zorkai#574 -- canonical 'class three activation form' phrasing now activates the spacecraft (AB-113 fixed)  · _open_

- game `stationfall` · area `Spacetruck` · category `puzzle-step` · target_sha `3aa201c`
- command: `put class three activation form in slot`

Release 2.10.0 (deploy run 34709696967, release event, completed/success 2026-09-12T18:00:03Z) verified live on the Stationfall prod backend. AB-113 / zorkai#568 regressed no more: the walkthrough's own phrasing now resolves at the autopilot slot. Driven black-box through the extracted Stationfall spine (steps 0-11, all clean), then the launch sequence continued manually with the runtime-computed course heading (course 409 from CurrentTime 4887 via ((T/50-132)^2/4)+103). Every downstream beat the bug had silenced now fires in order: engines whine, roars out of the cargo bay, fuel three-quarters, braking rockets, fuel one-quarter, space station resolves, 'Docking bay one is occupied. Defaulting to bay two.' + 'Stationfall.', score 0 -> 5. Before the fix, this command returned 'There'\''s no room.' and every subsequent wait returned only 'Time passes...'.

## AB-115 [INFO] VERIFIED in 2.10.0 prod: zorkai#571 -- 'put good in cube' (bare adjective) now performs the Course Control bedistor swap  · _open_

- game `planetfall` · area `MECH:planetary-defense-bedistor` · category `parser-gap` · target_sha `3aa201c`
- command: `put good in cube`

Release 2.10.0 verified live on the Planetfall prod backend. zorkai#550 fixed: GoodBedistor now registers the bare adjective 'good', so the bare-adjective phrasing resolves instead of collapsing to narrator prose with no state change. Verified at Course Control with the good bedistor and wide-nosed pliers in inventory and the cube open on the fused bedistor. Both phrasings confirmed from the same checkpoint (save/restore fork): the newly fixed bare 'good' and the qualified 'good bedistor' that already worked, plus the sibling guard 'take fused with pliers'. Score advanced 42 -> 48 (the 6-point Course Control repair) on both. NOTE ON SETUP: the spine replay was confounded before Course Control -- spine step 229 'open pocket' hit a live disambiguation prompt in Lab Storage ('Do you mean the patrol uniform pocket or the lab uniform pocket?', the worn patrol uniform vs the lab uniform on the rack), which consumed step 230 'take teleportation' as its answer, so the teleportation access card was never acquired and the Library/pliers/bedistor leg (steps 235-261) replayed against the wrong map. Preconditions were therefore restored with controlled white-box setup ('god mode take pliers', 'god mode take good bedistor') rather than faked or asserted; the cube survived the god-mode Repository rebuild (still open, still holding the fused bedistor, verified via state). The disambiguation collision itself is unrelated to 2.10.0 and is the known class tracked in DISAMBIGUATION_PLAN.md.

## AB-116 [INFO] VERIFIED in 2.10.0 prod: zorkai#563 -- Stationfall GlobalScenery, the new room scenery, and the spacetruck exterior object all answer live  · _open_

- game `stationfall` · area `Deck Twelve` · category `narrator-hallucination` · target_sha `3aa201c`
- command: `examine wall / examine corridor / examine spacetruck`

Release 2.10.0 verified live on the Stationfall prod backend, narrator OFF so only the engine's own authored strings can show through. All seven GlobalScenery entries answer with the exact shipped text in Deck Twelve (wall/walls, ceiling, air, me, hands, insignia; 'floor' not separately probed). The two new room Scenery entries answer (Deck Twelve 'corridor', Cargo Bay Entrance 'entrance'). The new spacetruck exterior object answers in the Cargo Bay: 'examine spacetruck' gives the authored description with the live hatch state, 'launch truck' -> 'You'\''re not even in it!', 'enter truck' with the hatch closed -> 'The spacetruck'\''s hatch is closed.' The SceneryItem namespace move (GameEngine.Location -> Model.Location) caused no regression: Zork's pre-existing North of House scenery still answers ('examine house', 'examine boards'). As PR #563 states, Zork and Planetfall gain the GlobalScenery capability without populating it, so 'examine wall' in Zork still falls through to the narrator -- expected, not a regression. Separately: 'take truck' in the Cargo Bay returns 'You can'\''t enter that.' (EnterSubLocationEngine.cs:49) rather than the item'\''s authored CannotBeTakenDescription 'It'\''s a twelve-meter spacecraft.' -- the prod parser classified a take as an enter intent; low, parser classification, not a #563 defect.

## AB-118 [INFO] 2.11.0 verified in prod: PR #572 Comm Room flask possession guard (issue #547)  · _open_

- game `planetfall` · area `Comm Room` · category `release-verification` · target_sha `3aa201c`
- command: `pour fluid into hole`

All five sub-cases of PR #572 confirmed live on prod 2.11.0. (1) Flask dropped in the Comm Room, pour -> 'You're not holding the flask.'; console stays black, flask stays full. (2) Flask left in Tower Core, pour -> engine falls through (quiet sentinel), remote flask NOT drained and enunciator NOT advanced - the puzzle-bypass/score-loss bug from #547 is gone. (3) Holding the flask still pours normally (gray light) - guard is a no-op on the happy path. (4) Flask stowed in the Patrol uniform pocket still pours - container-aware IsCarrying, not flat HasItem (#503 correction). (5) After a wrong-colour pour shuts the console down, the critical description again ends with the funnel-hole sentence.

## AB-120 [INFO] 2.12.0 verified in prod: PR #579 scenery reachable from the take path (issue #577)  · _open_

- game `zork` · area `North of House` · category `release-verification` · target_sha `0772234`
- command: `take house`

Zork I North of House. Before (per PR): 'get house' answered but 'take house' fell through to the narrator. On prod 2.12.0 both phrasings return the authored refusal, and the verb family agrees: take/get/grab/hold/acquire/snatch all give 'You can't take a house with you.' and take/get/pick up boards all give 'The boards won't budge.' Narrator-ON gives the same static string. Planetfall-side scenery was NOT independently exercised (covered only by the PR's own sweep test). Note: 'take house' at WEST of House still returns the sentinel, but that room declares no Scenery at all - a pre-existing content gap, not a #579 regression.

## AB-125 [INFO] 'walk to the window' at Behind House (open) moves you into the Kitchen; #604's walk-to guard is bypassed by the goto shape  · _open_

- game `zork` · area `Behind House` · category `parser-routing` · target_sha `ab8008a`
- command: `walk to the window`

Prod 3.2.1, 5/5 from a verified Behind House checkpoint (also 'walk to the kitchen window', 'go to the window'). With the window closed it answers 'The kitchen window is closed.', which shows it's the goto/DestinationNavigation path (#602 made the window a goto destination), not KitchenWindow's act-walk branch, where #604 put the walk-to guard. 'step toward the window' and 'approach the window' correctly stay put. The original answers V-WALK-TO 'It's here!' (gsyntax.zil:538, gverbs.zil:1586-1592). The user ruled it NOT a regression (moving in is acceptable) - logged as info, not filed.

## AB-126 [INFO] 'look in the window' returns the examine text, not the far-side view; NormalizeLookAt rewrites it before the parser  · _open_

- game `zork` · area `Behind House` · category `parser-preposition` · target_sha `ab8008a`
- command: `look in the window`

Prod 3.2.1, 3/3 (also 'look inside the window'): 'The kitchen window is open, but I can't tell what's beyond it.' GameEngine.NormalizeLookAt (#396) rewrites 'look in X' to 'examine X' before parsing, so KitchenWindow's look branch never runs. #602's LookingThroughTheWindow 'look in' case passes only because the mocked IAIParser ignores its input. The original's LOOK IN = V-LOOK-INSIDE (gsyntax.zil:306) is answered by KITCHEN-WINDOW-F (1actions.zil:257-262); EXAMINE skips it (gverbs.zil:626-628). 'look through/out of the window' work. The user ruled it NOT a regression - logged as info, not filed.

## AB-128 [INFO] 3.2.1 verified in prod: #607 shipped the web clients; the 3.2.0 bundle (#598-#606) passes, 0 regressions  · _open_

- game `zork` · area `Behind House` · category `release-verification` · target_sha `ab8008a`
- command: `enter the house`

3.2.1 = one commit, #607 (deploy fix). 3.1.0 and 3.2.0 deploys had pushed the Lambdas but failed at Build Front End Zork (hints_enabled TS2339), so the backends were on 3.2.0 while the web clients sat on 3.0.0. Deploy run 50226948905 (release, success) synced both clients: newzork.ai and planetfall.ai bundles carry version 3.2.1, the prod base_url and hints_enabled=false, Last-Modified 04:49Z. Verified live: #602/#604 window: 12 entry phrasings reach the Kitchen, 6 exit phrasings leave, 5 phrasings with the window closed answer 'The kitchen window is closed.', look through/out of works both sides, 'climb out of the window' outside and 'walk around' stay put, 'go into the house' inside answers 'You're already in the house.', Clearing 'go to the forest' reaches Forest Path, 'climb tree' goes up. #605: close it after going through the window closes the window (not a carried open sack), both directions; drop it after a move by room name (+look/+inventory) drops the carried item, 3/3. #606: narrator recalls a token from two turns back across separate web requests, Zork and Planetfall. #600: 'tell me about my location' is a Look; 0/20 narrator replies have curly quotes (8 with quotes); gpt-5.4 voice. #598/#601: narrationToken on GET and POST in both games; /narrate returns 403 for no/forged/tampered/arbitrary/wrong-room; a valid Zork call returns 200 audio/mpeg (14.6 KB MP3). Not gameplay-testable: #599 (model list, CI check, alarms). Not exercised: the narrator-voice UI toggle and Safari unlock (browser only); climb in the boat/out of bed (#604); praying at the altar forgets the left object (#605). Info AB-125/AB-126 (walk to / look in window; user ruled not regressions).

## AB-132 [INFO] 3.4.0 smoke-tested in prod: 2 new bugs (#632, #633), open #625 and #628 now live, the rest passes  · _open_

- game `zork` · area `Living Room` · category `release-verification` · target_sha `650a71c`
- command: `take everything but the sword`

Deploy run 52170578332 success; both web bundles carry 3.4.0. Tag 3.3.0 points at the same commit (650a71c). PASS: #611 (limerick no/yes/no-it's-terrible 6/6 when read right before answering; player input, chronometer number and narrator's own reply recalled); #618 (GET intro time stable and first move continues it, Planetfall and Stationfall 3/3 each); #620 (reload after free commands shows a look, both games); #624 (exclusions, groups, held containers, missing items, trophy-case points, load limit, 'drop them' reply, which-one replies incl. a new command); #615/#617/#627 in Chromium on the live sites. PARTIAL: #621 (idioms, him, it OK; #625 'read it' ID card 3/3 still asks; #633); #623 (speech to Floyd OK; #628 'what is floyd holding?' lifts him 3/3). Not gameplay-testable: #610, #616, #619, #622. Not exercised: two-pronoun don't-know message, Floyd's held card, Planetfall two-red-doors case, Firefox/WebKit. Restore by name returned HTTP 500 because the harness sent the name as the id.
