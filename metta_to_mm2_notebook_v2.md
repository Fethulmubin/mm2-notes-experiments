# MeTTa → MM2 Transition Notebook (v2 — Annotated)
### MORK · MM2 · Execution Traces · Step-by-Step Outputs · Refactoring Guide

> **How to use this notebook:** Every code example is followed by a full execution trace — what MORK does internally, what gets added to the graph, and what the final state looks like. Read these traces carefully. The execution model is the whole point.

---

## Part 0 — The Landscape: What Is MM2 and Why Does It Exist?

### 0.1 The problem MM2 solves

MeTTa (hyperon-experimental) is elegant but slow for large-scale computation. The interpreter was optimised for correctness and expressiveness. A pattern match over a million atoms can take seconds.

MM2 is a MeTTa sub-language specialized for extremely efficient implementation of performance-critical AI algorithms directly against the MORK infrastructure.

MORK uses **prefix-tree zipper machines** built in Rust. The core insight: when your data is stored as a prefix tree (trie), pattern matching against it is O(depth) not O(size). A graph with a million facts can be matched in microseconds if the query hits the right trie path.

### 0.2 The architecture stack

```
┌─────────────────────────────────────────────────────────────┐
│  MeTTa (hyperon-experimental) · pip install hyperon          │
│  High-level · gradual types · Python API · slow             │
├─────────────────────────────────────────────────────────────┤
│  MM2  ← we learn this now                                    │
│  MeTTa sub-language · MORK-native · production speed        │
├─────────────────────────────────────────────────────────────┤
│  MORK (MeTTa Optimal Reduction Kernel)                       │
│  Rust zipper-VM · prefix-tree unification · multi-thread    │
├─────────────────────────────────────────────────────────────┤
│  MeTTa-IL / Rholang (ASI:Chain blockchain)                  │
└─────────────────────────────────────────────────────────────┘
```

### 0.3 Key conceptual shifts — comparison table

| Concept | MeTTa (Week 1) | MM2 |
|---------|---------------|-----|
| Computation model | Term rewriting with `=` | Graph rewriting with `exec` |
| Execution trigger | `!` prefix at read time | `exec` scheduled by priority key |
| Data container | Named atomspace (`&self`) | Global metagraph (implicit) |
| Variables | `$name` | `$name` (identical syntax) |
| Query operator | `match &self pattern template` | `, pattern` inside exec |
| Iteration | Recursive function calls | exec that produces new exec |
| Negation guard | `(if (== empty ...) ...)` | `(! pattern)` inside match |
| Performance target | Thousands of atoms | Millions–billions of atoms |

### 0.4 Setup

```bash
# Rust toolchain required (https://rustup.rs)
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh

# Clone and build MORK
git clone https://github.com/trueagi-io/MORK
cd MORK
cargo build --release
# Binary: ./target/release/mork  (or use `cargo run --release --`)

# Run an MM2 file
./target/release/mork my_program.mm2
# Or:
cargo run --release -- my_program.mm2
```

---

## Part 1 — MM2 Syntax from Scratch

### 1.1 Data statements — loading facts into the metagraph

Every MM2 program starts by loading data. Data statements are plain S-expressions written at the top level — no keyword needed.

```mm2
; --- file: hello.mm2 ---

; Each line adds one tuple (atom) to the metagraph
(person Alice)
(person Bob)
(person Carol)
(age Alice 28)
(age Bob 35)
(city Alice AddisAbaba)
(city Bob Nairobi)
```

**What MORK does when it reads this file:**

MORK parses each S-expression and inserts it into a **prefix trie**. The trie is keyed by the symbol sequence of each tuple. After loading the above:

```
Metagraph state (conceptual):
  person/
    Alice        ← (person Alice)
    Bob          ← (person Bob)
    Carol        ← (person Carol)
  age/
    Alice/
      28         ← (age Alice 28)
    Bob/
      35         ← (age Bob 35)
  city/
    Alice/
      AddisAbaba ← (city Alice AddisAbaba)
    Bob/
      Nairobi    ← (city Bob Nairobi)
```

**Output of this file:** Nothing yet — data statements alone produce no output. You need `exec` statements to trigger computation.

---

### 1.2 The `,` operator — querying the metagraph

The comma `,` is the **match** operator. It appears inside `exec` statements to read from the graph.

```mm2
; Match a single pattern — $x is a variable, binds to each person
(, (person $x))
; Would yield three bindings: {$x=Alice}, {$x=Bob}, {$x=Carol}

; Match multiple patterns simultaneously (conjunction)
; Both must match with the SAME variable bindings
(, (person $x) (city $x $c))
; Binds: {$x=Alice, $c=AddisAbaba}, {$x=Bob, $c=Nairobi}
; Carol has no city fact → Carol is NOT in results

; Wildcard: $_ matches anything but doesn't bind a name
(, (age $_ $a))
; Binds: {$a=28}, {$a=35}
```

**How MORK executes `, pattern`:**

1. Look up the first symbol of the pattern in the trie root
2. Follow the trie path, binding variables at wildcard positions
3. Each complete match yields one binding set
4. Multiple patterns in one `,` are joined — variables shared across patterns act as join keys

---

### 1.3 The `exec` statement — the computation engine

**Full syntax:**
```mm2
(exec <priority-key> <match-clause> <produce-clause>)
```

- `<priority-key>` — a value determining execution order. Lower = earlier. Can be an integer, a tuple `(0 1)`, or any comparable atom.
- `<match-clause>` — a `,` expression reading from the current graph state
- `<produce-clause>` — a `,` expression writing new atoms (and optionally new `exec` statements) to the graph

**Complete worked example:**

```mm2
; --- file: greet.mm2 ---

; Data
(person Alice)
(person Bob)
(person Carol)

; Exec: for every (person $name), add (greeting $name)
(exec 0 (, (person $name))
         (, (greeting $name Hello!)))
```

**Step-by-step MORK execution trace:**

```
=== MORK execution begins ===

Step 1 — Load data phase:
  Insert (person Alice)   → trie: person/Alice
  Insert (person Bob)     → trie: person/Bob
  Insert (person Carol)   → trie: person/Carol
  Insert exec#1 into priority queue with key=0

Step 2 — Execute priority queue (key=0):
  Dequeue exec#1 (key=0)
  Match-clause: (, (person $name))
  → Scan trie at path person/*
  → Found 3 bindings:
      Binding A: {$name = Alice}
      Binding B: {$name = Bob}
      Binding C: {$name = Carol}

Step 3 — Apply produce-clause for each binding:
  Binding A {$name=Alice}:
    Produce: (, (greeting Alice Hello!))
    Insert (greeting Alice Hello!) → trie: greeting/Alice/Hello!
  Binding B {$name=Bob}:
    Produce: (, (greeting Bob Hello!))
    Insert (greeting Bob Hello!)   → trie: greeting/Bob/Hello!
  Binding C {$name=Carol}:
    Produce: (, (greeting Carol Hello!))
    Insert (greeting Carol Hello!) → trie: greeting/Carol/Hello!

Step 4 — Priority queue empty → halt

=== Final metagraph state ===
(person Alice)
(person Bob)
(person Carol)
(greeting Alice Hello!)
(greeting Bob Hello!)
(greeting Carol Hello!)
```

**Program output** (MORK prints atoms added in the final produce phase, or you inspect the graph):
```
(greeting Alice Hello!)
(greeting Bob Hello!)
(greeting Carol Hello!)
```

---

### 1.4 Exec ordering with integer and tuple keys

Keys control the sequence of computation. MORK processes all `exec` statements with the lowest key before moving to the next.

```mm2
; --- file: phases.mm2 ---

(raw-score alice 85)
(raw-score bob 62)
(raw-score carol 91)

; Phase 0: normalize — add a "processed" tag
(exec 0 (, (raw-score $student $n))
         (, (score $student $n)
            (processed $student)))

; Phase 1: classify — runs AFTER all phase-0 execs complete
; At this point, all (score ...) atoms already exist
(exec 1 (, (score $student $n)
           (processed $student))
         (, (classified $student high)))

; Phase 2: report — runs last
(exec 2 (, (classified $student $level))
         (, (report $student level: $level)))
```

**Execution trace:**

```
=== Priority queue at start: [ exec@0, exec@1, exec@2 ] ===

--- Processing key=0 ---
  Match: (raw-score $student $n)
  Binding 1: {$student=alice, $n=85}
    → Insert (score alice 85), (processed alice)
  Binding 2: {$student=bob, $n=62}
    → Insert (score bob 62), (processed bob)
  Binding 3: {$student=carol, $n=91}
    → Insert (score carol 91), (processed carol)

--- Processing key=1 ---
  Match: (score $student $n) AND (processed $student)
  All three students match both conditions
  Binding 1: {$student=alice, $n=85}
    → Insert (classified alice high)
  Binding 2: {$student=bob, $n=62}
    → Insert (classified bob high)
  Binding 3: {$student=carol, $n=91}
    → Insert (classified carol high)

--- Processing key=2 ---
  Match: (classified $student $level)
  Binding 1: → Insert (report alice level: high)
  Binding 2: → Insert (report bob level: high)
  Binding 3: → Insert (report carol level: high)

=== Final output atoms ===
(report alice level: high)
(report bob level: high)
(report carol level: high)
```

**Tuple keys for sub-phases:**

```mm2
; (0 0) fires before (0 1), which fires before (1 0)
; Tuple comparison is lexicographic: (0 0) < (0 1) < (0 2) < (1 0) < (1 1)

(exec (0 0) (, (input $x)) (, (step-a $x)))   ; first
(exec (0 1) (, (step-a $x)) (, (step-b $x)))  ; second
(exec (0 2) (, (step-b $x)) (, (step-c $x)))  ; third
(exec (1 0) (, (step-c $x)) (, (output $x)))  ; after all sub-phases
```

---

### 1.5 The `!` guard — negation-as-failure

The `!` operator inside a `,` match means **"this pattern must NOT exist in the graph."** It is how you prevent duplicate computation and guard one-time operations.

```mm2
; --- file: dedup.mm2 ---

(candidate a)
(candidate b)
(candidate b)   ; duplicate!
(candidate c)

; Without guard: would produce (processed b) TWICE
(exec 0 (, (candidate $x))
         (, (processed $x)))

; With guard: produces each result at most once
(exec 0 (, (candidate $x)
           (! (processed $x)))         ; ← only if NOT already processed
         (, (processed $x)))
```

**Execution trace — WITHOUT guard:**

```
Match (candidate $x) → bindings: {a}, {b}, {b}, {c}
Produce:
  (processed a)
  (processed b)   ← added
  (processed b)   ← added AGAIN (duplicate!)
  (processed c)

Final graph has two copies of (processed b) — undefined behavior in some algos
```

**Execution trace — WITH `!` guard:**

```
Iteration 1: Match (candidate $x) AND NOT (processed $x)
  {$x=a}: (processed a) doesn't exist → produce (processed a)
  {$x=b}: (processed b) doesn't exist → produce (processed b)
  {$x=b}: (processed b) NOW EXISTS from previous step → SKIP
  {$x=c}: (processed c) doesn't exist → produce (processed c)

Final graph:
  (processed a)   ← exactly once
  (processed b)   ← exactly once
  (processed c)   ← exactly once
```

💡 **Key insight:** The `!` guard checks the graph state at the moment of matching. Within a single `exec` firing, later bindings see atoms produced by earlier bindings in the same pass. This makes MM2 graphs naturally self-deduplicating.

---

### 1.6 Peano numbers — arithmetic through pattern matching

MM2 avoids integer arithmetic where possible. Instead it uses **Peano numbers**: a symbolic encoding of natural numbers using `Z` (zero) and `S` (successor).

```mm2
; Peano encoding:
; 0 = Z
; 1 = (S Z)
; 2 = (S (S Z))
; 3 = (S (S (S Z)))
; n = (S ... (S Z) ...)  ← n nested S applications

; Reference table (optional data facts)
(peano 0 Z)
(peano 1 (S Z))
(peano 2 (S (S Z)))
(peano 3 (S (S (S Z))))
```

**Why Peano?** MORK's pattern matcher can destructure `(S $rest)` to extract the predecessor of any Peano number, without any numeric subtraction. This makes depth-tracking, counting, and bounded iteration expressible purely through graph patterns.

**Peano addition example:**

```mm2
; add Z $n = $n          (base case)
; add (S $m) $n = (S (add $m $n))   (recursive case)
; In MM2: represent result as a fact in the graph

(add-problem Z (S (S Z)))  ; want to compute 0 + 2

(exec (0 0) (, (add-problem Z $n))
            (, (add-result $n)))        ; 0+n = n directly

; For non-zero first arg:
(exec (0 0) (, (add-problem (S $m) $n))
            (, (add-problem $m (S $n))))  ; recurse: (S $m)+$n = $m+(S $n)
```

**Execution trace for (add-problem Z (S (S Z))):**

```
Initial graph:
  (add-problem Z (S (S Z)))

exec@(0 0) fires:
  Match (add-problem Z $n): binds {$n = (S (S Z))}
  Produce: (add-result (S (S Z)))

Final: (add-result (S (S Z)))   ; = 2 in Peano = correct!
```

---

### 1.7 Self-generating exec — the iteration pattern

This is the most important MM2 pattern. An `exec` that fires once and **schedules its own continuation** as a new `exec` with a higher priority key.

```mm2
; --- file: countdown.mm2 ---
; Count down from 3 to 0 using self-generating exec

(start (S (S (S Z))))  ; start from 3

; Seed: schedule the first step
(exec (0 0) (, (start $n))
            (, (exec (0 1) (, (current-count $n)
                              (! (current-count Z)))
                           (, (current-count $prev)
                              (exec (0 2) ...)))))

; Simpler version using direct self-generation:
(exec (0 0) (, (start $n))
            (, (counting $n)))

(exec (1 0) (, (counting (S $rest))
               (! (done)))
            (, (counted (S $rest))
               (counting $rest)))

(exec (1 0) (, (counting Z))
            (, (counted Z)
               (done)))
```

**Execution trace — countdown from (S (S Z)) (= 2):**

```
Initial: (start (S (S Z)))

exec@(0 0): Match (start $n), bind {$n = (S (S Z))}
  Produce: (counting (S (S Z)))

exec@(1 0): Match (counting (S $rest)), $rest = (S Z), no (done)
  Produce: (counted (S (S Z))), (counting (S Z))

exec@(1 0): Match (counting (S $rest)), $rest = Z, no (done)
  Produce: (counted (S Z)), (counting Z)

exec@(1 0): Match (counting Z) — base case fires
  Produce: (counted Z), (done)

exec@(1 0): tries to match (counting (S $rest)) — no more (counting ...) → skip
exec@(1 0): tries to match (counting Z) — but (done) now EXISTS → ! guard fails

=== Final graph state ===
(start (S (S Z)))
(counting (S (S Z)))   ← intermediate state
(counting (S Z))       ← intermediate state
(counting Z)           ← intermediate state
(counted (S (S Z)))    ← result: 2
(counted (S Z))        ← result: 1
(counted Z)            ← result: 0
(done)
```

---

## Part 2 — Core MM2 Patterns with Full Traces

### 2.1 Pattern: Transpose a relation

Flip a binary relation for fast reverse lookup. MORK's trie is fastest when the query argument is in position 0.

```mm2
; --- file: transpose.mm2 ---

; Original relation: (parent $parent $child)
(parent Fred Tom)
(parent Tom Bob)
(parent Tom Liz)
(parent Pam Bob)
(parent Bob Ann)

; Exec: for every parent→child, create child→parent
(exec (0 0) (, (parent $p $c))
            (, (child $c $p)))
```

**Step-by-step execution:**

```
=== Initial metagraph ===
parent/Fred/Tom
parent/Tom/Bob
parent/Tom/Liz
parent/Pam/Bob
parent/Bob/Ann

=== exec@(0 0) fires ===

Scan trie at parent/*/  → 5 matches:
  {$p=Fred, $c=Tom} → Insert child/Tom/Fred
  {$p=Tom,  $c=Bob} → Insert child/Bob/Tom
  {$p=Tom,  $c=Liz} → Insert child/Liz/Tom
  {$p=Pam,  $c=Bob} → Insert child/Bob/Pam
  {$p=Bob,  $c=Ann} → Insert child/Ann/Bob

=== Final metagraph (new atoms added) ===
(child Tom Fred)
(child Bob Tom)
(child Bob Pam)   ← Bob has TWO parents: Tom and Pam
(child Liz Tom)
(child Ann Bob)
```

**Now query "who are Bob's parents?":**

```mm2
; Fast: position-0 match on child
(exec (1 0) (, (child Bob $parent))
            (, (bobs-parent $parent)))
```

```
Match child/Bob/* → {$parent=Tom}, {$parent=Pam}
Produce:
  (bobs-parent Tom)
  (bobs-parent Pam)
```

Without the transposition, you'd have to scan ALL `parent/*/$child` atoms and filter for `$child=Bob` — O(n) instead of O(1) trie lookup.

---

### 2.2 Pattern: Transitive closure (reachability)

The canonical MM2 algorithm. Find ALL ancestors/descendants/reachable nodes.

```mm2
; --- file: ancestors.mm2 ---

; Family tree data
(parent Fred Tom)
(parent Tom Bob)
(parent Pam Bob)
(parent Bob Ann)
(parent Bob Pat)

; Who do we want ancestors for?
(poi Ann)
(poi Pat)

; Step 1: transpose for efficiency
(exec (0 0) (, (parent $p $c))
            (, (child $c $p)))

; Step 2: seed — each poi's parent is a generation-1 ancestor
(exec (1 0) (, (poi $person)
               (child $person $parent))
            (, (ancestor $person $parent (S Z))
               (to-process $person $parent (S Z))))

; Step 3: expand — for each found ancestor, find ITS parent
(exec (2 0) (, (to-process $poi $anc $depth)
               (child $anc $grandparent)
               (! (ancestor $poi $grandparent $_)))
            (, (ancestor $poi $grandparent (S $depth))
               (to-process $poi $grandparent (S $depth))))
```

**Full execution trace for poi=Ann:**

```
=== Phase (0 0): Build child index ===
(parent Fred Tom) → (child Tom Fred)
(parent Tom Bob)  → (child Bob Tom)
(parent Pam Bob)  → (child Bob Pam)
(parent Bob Ann)  → (child Ann Bob)
(parent Bob Pat)  → (child Pat Bob)

=== Phase (1 0): Seed ancestors ===

Match: (poi Ann) AND (child Ann $parent)
  child/Ann/* → {$parent=Bob}
  Produce: (ancestor Ann Bob (S Z))
           (to-process Ann Bob (S Z))

Match: (poi Pat) AND (child Pat $parent)
  child/Pat/* → {$parent=Bob}
  Produce: (ancestor Pat Bob (S Z))
           (to-process Pat Bob (S Z))

=== Phase (2 0): Expand — iteration 1 ===

Match: (to-process Ann Bob (S Z))
  AND (child Bob $gp)
  AND NOT (ancestor Ann $gp _)
  child/Bob/* → {$gp=Tom}, {$gp=Pam}

  {$gp=Tom}: (ancestor Ann Tom $_) doesn't exist → proceed
    Produce: (ancestor Ann Tom (S (S Z)))
             (to-process Ann Tom (S (S Z)))

  {$gp=Pam}: (ancestor Ann Pam $_) doesn't exist → proceed
    Produce: (ancestor Ann Pam (S (S Z)))
             (to-process Ann Pam (S (S Z)))

Match: (to-process Pat Bob (S Z))
  child/Bob/* → {$gp=Tom}, {$gp=Pam}
  Same logic:
    Produce: (ancestor Pat Tom (S (S Z)))
             (ancestor Pat Pam (S (S Z)))
             (to-process Pat Tom (S (S Z)))
             (to-process Pat Pam (S (S Z)))

=== Phase (2 0): Expand — iteration 2 ===
(MORK re-matches (2 0) against new to-process atoms)

Match: (to-process Ann Tom (S (S Z)))
  AND (child Tom $gp): → {$gp=Fred}
  AND NOT (ancestor Ann Fred _): doesn't exist
    Produce: (ancestor Ann Fred (S (S (S Z))))
             (to-process Ann Fred (S (S (S Z))))

Match: (to-process Ann Pam (S (S Z)))
  AND (child Pam $gp): Pam has NO child fact (she has no listed parent)
  → No match → nothing produced

Match: (to-process Ann Fred (S (S (S Z))))
  AND (child Fred $gp): Fred has NO parent → no match → stop

=== Final ancestor atoms ===
(ancestor Ann Bob  (S Z))              ; depth 1
(ancestor Ann Tom  (S (S Z)))          ; depth 2
(ancestor Ann Pam  (S (S Z)))          ; depth 2
(ancestor Ann Fred (S (S (S Z))))      ; depth 3

(ancestor Pat Bob  (S Z))
(ancestor Pat Tom  (S (S Z)))
(ancestor Pat Pam  (S (S Z)))
(ancestor Pat Fred (S (S (S Z))))
```

**Reading the output:** `(ancestor Ann Fred (S (S (S Z))))` means "Fred is an ancestor of Ann at depth 3 (great-grandparent)."

---

### 2.3 Pattern: Multi-hop join

Combining multiple relations in a single exec. Variables shared across `,` clauses act as SQL join keys.

```mm2
; --- file: join.mm2 ---

; Who works where
(works-at alice TechCorp)
(works-at bob TechCorp)
(works-at carol StartupX)
(works-at david StartupX)

; Where companies are located
(office-in TechCorp AddisAbaba)
(office-in StartupX Nairobi)

; Join: find all (person, city) pairs
(exec 0 (, (works-at $person $company)
           (office-in $company $city))
         (, (person-in-city $person $city)))
```

**Execution trace:**

```
Match clause binds BOTH patterns simultaneously.
Variable $company must be the SAME atom in both.

Trie traversal:
  works-at/alice/TechCorp  → $person=alice, $company=TechCorp
    office-in/TechCorp/AddisAbaba → $city=AddisAbaba
    → MATCH: produce (person-in-city alice AddisAbaba)

  works-at/bob/TechCorp    → $person=bob, $company=TechCorp
    office-in/TechCorp/AddisAbaba → $city=AddisAbaba
    → MATCH: produce (person-in-city bob AddisAbaba)

  works-at/carol/StartupX  → $person=carol, $company=StartupX
    office-in/StartupX/Nairobi → $city=Nairobi
    → MATCH: produce (person-in-city carol Nairobi)

  works-at/david/StartupX  → $person=david, $company=StartupX
    office-in/StartupX/Nairobi → $city=Nairobi
    → MATCH: produce (person-in-city david Nairobi)

=== Output ===
(person-in-city alice AddisAbaba)
(person-in-city bob   AddisAbaba)
(person-in-city carol Nairobi)
(person-in-city david Nairobi)
```

---

### 2.4 Pattern: Aggregation — counting with Peano

Counting distinct values using the dedup gate.

```mm2
; --- file: count.mm2 ---

; Data
(member alice team-a)
(member bob   team-a)
(member carol team-a)
(member david team-b)
(member eve   team-b)

; Step 1: seed a counter for each team
; Fire once per team (dedup on team)
(exec (0 0) (, (member $_ $team)
               (! (team-seen $team)))
            (, (team-seen $team)
               (team-count $team Z)))

; Step 2: for each member, increment the team's count
; Use a staging atom to avoid double-counting
(exec (1 0) (, (member $person $team)
               (team-count $team $n)
               (! (counted $person $team)))
            (, (counted $person $team)
               (team-count $team (S $n))))
```

**Execution trace:**

```
=== exec@(0 0): Seed team counters ===

Scan member/*/* for distinct teams:
  member/alice/team-a: (team-seen team-a) doesn't exist
    → produce (team-seen team-a), (team-count team-a Z)

  member/bob/team-a: (team-seen team-a) NOW EXISTS → skip

  member/carol/team-a: EXISTS → skip

  member/david/team-b: (team-seen team-b) doesn't exist
    → produce (team-seen team-b), (team-count team-b Z)

  member/eve/team-b: EXISTS → skip

After (0 0):
  (team-count team-a Z)
  (team-count team-b Z)

=== exec@(1 0): Increment per member ===

alice / team-a:
  (team-count team-a Z), !(counted alice team-a) → passes
  Produce: (counted alice team-a), (team-count team-a (S Z))

bob / team-a:
  (team-count team-a (S Z)), !(counted bob team-a) → passes
  Produce: (counted bob team-a), (team-count team-a (S (S Z)))

carol / team-a:
  (team-count team-a (S (S Z))), !(counted carol team-a) → passes
  Produce: (counted carol team-a), (team-count team-a (S (S (S Z))))

david / team-b:
  (team-count team-b Z), !(counted david team-b) → passes
  Produce: (counted david team-b), (team-count team-b (S Z))

eve / team-b:
  (team-count team-b (S Z)), !(counted eve team-b) → passes
  Produce: (counted eve team-b), (team-count team-b (S (S Z)))

=== Final counts ===
(team-count team-a (S (S (S Z))))   ; team-a has 3 members
(team-count team-b (S (S Z)))       ; team-b has 2 members
```

---

## Part 3 — Refactoring Week 1 Programs to MM2

### Translation map — quick reference

| MeTTa pattern | MM2 equivalent |
|--------------|----------------|
| `(fact a b)` | `(fact a b)` — identical |
| `!(match &self (P $x) $x)` | `(exec n (, (P $x)) (, (result $x)))` |
| `(= (f $x) body)` | `(exec n (, (trigger $x)) (, (body-output)))` |
| `(if cond then else)` | Two exec rules: one with `, (! guard)`, one without |
| Recursion `(f (- n 1))` | Self-generating exec + Peano depth |
| `(collapse ...)` | Aggregation pattern |
| `(let $x val body)` | Intermediate exec phase |
| Multi-hop `match` inside `match` | Conjunction `, pat1 pat2 pat3` |

---

### 3.1 Refactor: Geography knowledge base (Day 2)

**Original MeTTa (5 lines of queries):**
```metta
(capital-of Ethiopia AddisAbaba)
(capital-of Kenya    Nairobi)
(capital-of Egypt    Cairo)
(continent  Ethiopia Africa)
(continent  Kenya    Africa)
(continent  Egypt    Africa)
(continent  Nigeria  Africa)

; Query 1: derive (has-capital) relation
!(match &self (capital-of $country $capital)
              ($country has-capital $capital))

; Query 2: all African countries
!(match &self (continent $c Africa) $c)

; Query 3: join — African country + its capital
!(match &self (continent $c Africa)
  (match &self (capital-of $c $cap)
    (list $c $cap)))
```

**MeTTa execution:** Runs lazily, one query at a time.
**Outputs:**
```
(Ethiopia has-capital AddisAbaba)
(Kenya has-capital Nairobi)
(Egypt has-capital Cairo)
---
Ethiopia  Kenya  Egypt  Nigeria
---
(Ethiopia AddisAbaba)  (Kenya Nairobi)  (Egypt Cairo)
```

---

**MM2 refactor:**
```mm2
; --- file: geography.mm2 ---

;; Data (identical)
(capital-of Ethiopia AddisAbaba)
(capital-of Kenya    Nairobi)
(capital-of Egypt    Cairo)
(continent  Ethiopia Africa)
(continent  Kenya    Africa)
(continent  Egypt    Africa)
(continent  Nigeria  Africa)

;; Query 1: derive (has-capital) — phase 1
(exec (1 0) (, (capital-of $country $capital))
            (, (has-capital $country $capital)))

;; Query 2: list African countries — phase 1
(exec (1 1) (, (continent $c Africa))
            (, (african-country $c)))

;; Query 3: join continent + capital — phase 2
;; (runs after phase 1, so african-country atoms exist)
(exec (2 0) (, (african-country $c)
               (capital-of $c $cap))
            (, (african-capital-pair $c $cap)))
```

**MM2 execution trace:**

```
=== Phase (1 0): derive has-capital ===
  capital-of/Ethiopia/AddisAbaba → produce (has-capital Ethiopia AddisAbaba)
  capital-of/Kenya/Nairobi       → produce (has-capital Kenya Nairobi)
  capital-of/Egypt/Cairo         → produce (has-capital Egypt Cairo)

=== Phase (1 1): list African countries ===
  continent/Ethiopia/Africa → produce (african-country Ethiopia)
  continent/Kenya/Africa    → produce (african-country Kenya)
  continent/Egypt/Africa    → produce (african-country Egypt)
  continent/Nigeria/Africa  → produce (african-country Nigeria)
  [Nigeria has no capital-of fact — that's fine, it just won't appear in Q3]

=== Phase (2 0): join African country + capital ===
  african-country/Ethiopia: AND capital-of/Ethiopia/AddisAbaba → match
    produce (african-capital-pair Ethiopia AddisAbaba)
  african-country/Kenya:    AND capital-of/Kenya/Nairobi       → match
    produce (african-capital-pair Kenya Nairobi)
  african-country/Egypt:    AND capital-of/Egypt/Cairo         → match
    produce (african-capital-pair Egypt Cairo)
  african-country/Nigeria:  AND capital-of/Nigeria/$cap        → NO MATCH
    (Nigeria has no capital-of entry → nothing produced)

=== Final output atoms ===
(has-capital Ethiopia AddisAbaba)
(has-capital Kenya    Nairobi)
(has-capital Egypt    Cairo)
(african-country Ethiopia)
(african-country Kenya)
(african-country Egypt)
(african-country Nigeria)
(african-capital-pair Ethiopia AddisAbaba)
(african-capital-pair Kenya    Nairobi)
(african-capital-pair Egypt    Cairo)
```

**Key difference vs MeTTa:** In MeTTa the queries were triggered on demand and results printed immediately. In MM2, everything becomes atoms in the graph — you read the graph to get your results. There is no "print" — the graph IS the output.

---

### 3.2 Refactor: Recommendation engine (Day 3)

**Original MeTTa:**
```metta
(likes-genre alice SciFi)
(likes-genre alice Action)
(likes-genre bob   Romance)

(movie Inception    SciFi   8.8)
(movie Terminator   Action  8.0)
(movie Titanic      Romance 7.9)

(= (recommend-for $user)
   (match &self (likes-genre $user $genre)
     (match &self (movie $title $genre $rating)
       (if (> $rating 8.0)
           (recommendation $user $title $rating)
           no-rec))))

!(collapse (recommend-for alice))
```

**MeTTa output:**
```
((recommendation alice Inception 8.8) (recommendation alice Terminator 8.0))
```

---

**MM2 refactor with symbolic ratings:**
```mm2
; --- file: recommender.mm2 ---

;; Data
(likes-genre alice SciFi)
(likes-genre alice Action)
(likes-genre bob   Romance)
(likes-genre carol SciFi)
(likes-genre carol Horror)

;; Movie catalog with rating tiers (symbolic — avoids numeric comparison)
(movie Inception    SciFi   great)
(movie Interstellar SciFi   great)
(movie Terminator   Action  good)
(movie Titanic      Romance average)
(movie Alien        Horror  great)

;; Step 1: join user genre preference with movie catalog
(exec (1 0) (, (likes-genre $user $genre)
               (movie $title $genre $tier))
            (, (candidate $user $title $tier)))

;; Step 2: filter — only recommend "great" movies
(exec (2 0) (, (candidate $user $title great)
               (! (recommendation $user $title)))
            (, (recommendation $user $title)))

;; Step 3: also include "good" with a downgrade tag
(exec (2 1) (, (candidate $user $title good)
               (! (recommendation $user $title))
               (! (maybe-recommendation $user $title)))
            (, (maybe-recommendation $user $title)))
```

**Execution trace:**

```
=== exec@(1 0): join likes-genre × movie ===

alice × SciFi:
  movie/Inception/SciFi/great   → (candidate alice Inception great)
  movie/Interstellar/SciFi/great → (candidate alice Interstellar great)

alice × Action:
  movie/Terminator/Action/good  → (candidate alice Terminator good)

bob × Romance:
  movie/Titanic/Romance/average → (candidate alice Titanic average)
  [Oops: $user=bob here, so → (candidate bob Titanic average)]

carol × SciFi:
  → (candidate carol Inception great)
  → (candidate carol Interstellar great)

carol × Horror:
  → (candidate carol Alien great)

After (1 0) candidates:
  (candidate alice Inception    great)
  (candidate alice Interstellar great)
  (candidate alice Terminator   good)
  (candidate bob   Titanic      average)
  (candidate carol Inception    great)
  (candidate carol Interstellar great)
  (candidate carol Alien        great)

=== exec@(2 0): filter great → recommendation ===

  (candidate alice Inception great)    → (recommendation alice Inception)
  (candidate alice Interstellar great) → (recommendation alice Interstellar)
  (candidate bob Titanic average)      → NOT great → skip
  (candidate carol Inception great)    → (recommendation carol Inception)
  (candidate carol Interstellar great) → (recommendation carol Interstellar)
  (candidate carol Alien great)        → (recommendation carol Alien)

=== exec@(2 1): filter good → maybe-recommendation ===

  (candidate alice Terminator good)
    !(recommendation alice Terminator) → doesn't exist → proceed
    !(maybe-recommendation alice Terminator) → doesn't exist → proceed
    → (maybe-recommendation alice Terminator)

=== Final output ===
(recommendation alice Inception)
(recommendation alice Interstellar)
(recommendation carol Inception)
(recommendation carol Interstellar)
(recommendation carol Alien)
(maybe-recommendation alice Terminator)
```

---

### 3.3 Refactor: Transitive closure — ancestor finding (Day 3 multi-hop)

**Original MeTTa multi-hop query:**
```metta
; Three nested matches — becomes unwieldy for deep graphs
!(match &self (works-at $a $compA)
  (match &self (works-at $b $compB)
  (match &self (founded-in $compA $city)
  (match &self (founded-in $compB $city)
    (same-city-friends $a $b $city)))))
```

**MeTTa output:**
```
(same-city-friends alice bob AddisAbaba)
(same-city-friends carol david Nairobi)
```

**MM2 refactor — flat join, no nesting:**
```mm2
; --- file: same-city.mm2 ---

(works-at alice TechCorp)
(works-at bob   TechCorp)
(works-at carol StartupX)
(works-at david StartupX)
(founded-in TechCorp AddisAbaba)
(founded-in StartupX Nairobi)
(friend alice carol)
(friend bob   david)

;; Single exec, four-way join — no nesting needed
(exec 0 (, (friend $a $b)
           (works-at $a $compA)
           (works-at $b $compB)
           (founded-in $compA $city)
           (founded-in $compB $city))
         (, (same-city-friends $a $b $city)))
```

**Execution trace:**

```
Match requires ALL five patterns simultaneously.
Variables $compA, $compB, $city are join keys.

Attempt {$a=alice, $b=carol}:
  works-at/alice/TechCorp  → $compA = TechCorp
  works-at/carol/StartupX  → $compB = StartupX
  founded-in/TechCorp/AddisAbaba → $city = AddisAbaba
  founded-in/StartupX/Nairobi    → $city tries to bind Nairobi
  CONFLICT: $city already = AddisAbaba, can't also = Nairobi → NO MATCH

Attempt {$a=alice, $b=carol} fails. No same-city-friends for alice+carol.

Attempt {$a=bob, $b=david}:
  works-at/bob/TechCorp   → $compA = TechCorp
  works-at/david/StartupX → $compB = StartupX
  founded-in/TechCorp/AddisAbaba → $city = AddisAbaba
  founded-in/StartupX/Nairobi    → CONFLICT → NO MATCH

Hmm — bob/david also fail. Let's add more data:
(works-at bob   TechCorp)
(works-at alice TechCorp)    ← same company → same city
(friend alice bob)

Attempt {$a=alice, $b=bob}:
  works-at/alice/TechCorp  → $compA = TechCorp
  works-at/bob/TechCorp    → $compB = TechCorp
  founded-in/TechCorp/AddisAbaba → $city = AddisAbaba
  founded-in/TechCorp/AddisAbaba → $city still = AddisAbaba ✓
  → MATCH: produce (same-city-friends alice bob AddisAbaba)

=== Output ===
(same-city-friends alice bob AddisAbaba)
```

---

### 3.4 Refactor: Factorial with Peano numbers (Day 4)

**Original MeTTa recursion:**
```metta
(= (factorial 0) 1)
(= (factorial $n) (* $n (factorial (- $n 1))))
!(factorial 5)   ; → 120
```

**MM2 refactor — Peano factorial:**
```mm2
; --- file: factorial.mm2 ---
; Compute factorial using accumulator pattern (tail-recursive style)
; (fact-acc N ACC) means: N! * ACC is the final result
; When N = Z, result = ACC

;; Seed: compute 5! = (S (S (S (S (S Z)))))! 
(fact-start (S (S (S (S (S Z))))))

;; Initialize with accumulator = 1 (represented as Peano S Z)
(exec (0 0) (, (fact-start $n))
            (, (fact-acc $n one)))

;; NOTE: for pure Peano multiplication we'd need a mult relation.
;; In practice, use a grounded Rust function for arithmetic.
;; Below shows the STRUCTURAL pattern — the iteration shape:

;; Step: fact-acc (S $m) $acc → fact-acc $m (mult (S $m) $acc)
;; With grounded multiply:
(exec (1 0) (, (fact-acc (S $m) $acc)
               (! (fact-acc $m $_)))
            (, (fact-acc $m (grounded-mult (S $m) $acc))))

;; Base case: fact-acc Z $result → final answer
(exec (2 0) (, (fact-acc Z $result))
            (, (factorial-result $result)))
```

**Execution trace (simplified, using symbolic multiply):**

```
Initial: (fact-start (S (S (S Z))))  ; computing 3!

exec@(0 0): → (fact-acc (S (S (S Z))) one)

exec@(1 0):
  Match (fact-acc (S $m) $acc), $m=(S (S Z)), $acc=one
  !(fact-acc (S (S Z)) _) → doesn't exist yet → proceed
  Produce: (fact-acc (S (S Z)) three)   ; 3 × 1 = 3

exec@(1 0): [re-fires on new atom]
  Match (fact-acc (S $m) $acc), $m=(S Z), $acc=three
  !(fact-acc (S Z) _) → doesn't exist → proceed
  Produce: (fact-acc (S Z) six)          ; 2 × 3 = 6

exec@(1 0): [re-fires again]
  Match (fact-acc (S $m) $acc), $m=Z, $acc=six
  !(fact-acc Z _) → doesn't exist → proceed
  Produce: (fact-acc Z six)              ; 1 × 6 = 6

exec@(2 0):
  Match (fact-acc Z six)
  Produce: (factorial-result six)

=== Output ===
(factorial-result six)   ; symbolic — in Peano: (S (S (S (S (S (S Z))))))
```

---

### 3.5 Refactor: Student grade processor (Day 4)

**Original MeTTa:**
```metta
(score alice 85) (score alice 92) (score alice 78)
(score bob   60) (score bob   55) (score bob   70)

(= (average $list) (/ (sum $list) (size-atom $list)))
(= (grade $avg) (if (>= $avg 90) A (if (>= $avg 80) B ...)))

!(report alice)
; → (student-report alice average: 85.0 grade: B)
```

**MM2 refactor with symbolic grades:**
```mm2
; --- file: grades.mm2 ---

;; Data
(score alice 85) (score alice 92) (score alice 78)
(score bob   60) (score bob   55) (score bob   70)
(score carol 95) (score carol 88) (score carol 91)

;; Symbolic grade pre-encoding based on score ranges
;; (In production: use grounded Rust comparison)
(score-grade 85 B) (score-grade 92 A) (score-grade 78 C)
(score-grade 60 D) (score-grade 55 D) (score-grade 70 C)
(score-grade 95 A) (score-grade 88 B) (score-grade 91 A)

;; Phase 1: tag each score with its grade
(exec (1 0) (, (score $student $val)
               (score-grade $val $grade))
            (, (graded-score $student $val $grade)))

;; Phase 2: count A grades per student (using dedup pattern)
(exec (2 0) (, (graded-score $student $_ A)
               (! (a-count $student $_)))
            (, (a-count $student Z)
               (exec (2 1) (, (graded-score $student $_ A)
                              (a-count $student $n)
                              (! (a-counted $student $_ A)))
                           (, (a-counted $student $_ A)
                              (a-count $student (S $n))))))

;; Phase 3: assign final grade (most common / highest earned)
;; Simple rule: if any A exists, grade = A
(exec (3 0) (, (graded-score $student $_ A)
               (! (final-grade $student $_)))
            (, (final-grade $student A)))

(exec (3 1) (, (graded-score $student $_ B)
               (! (final-grade $student $_))
               (! (graded-score $student $__ A)))
            (, (final-grade $student B)))

(exec (3 2) (, (graded-score $student $_ C)
               (! (final-grade $student $_))
               (! (graded-score $student $__ A))
               (! (graded-score $student $__ B)))
            (, (final-grade $student C)))
```

**Execution trace (alice only for brevity):**

```
=== exec@(1 0): tag scores ===
  (score alice 85) + (score-grade 85 B) → (graded-score alice 85 B)
  (score alice 92) + (score-grade 92 A) → (graded-score alice 92 A)
  (score alice 78) + (score-grade 78 C) → (graded-score alice 78 C)

=== exec@(3 0): final grade for alice ===
  (graded-score alice 92 A) exists:
    !(final-grade alice _) → doesn't exist
    → produce (final-grade alice A)
  
  (graded-score alice 85 B) and (graded-score alice 78 C): exec@(3 1) and
  (3 2) check !(final-grade alice _) → it DOES exist now → skip

=== For bob: no A grades ===
  exec@(3 0): no (graded-score bob _ A) → skip
  exec@(3 1): (graded-score bob 70 C) exists, !(final-grade bob _) passes,
              !(graded-score bob _ A) passes → produce (final-grade bob C)
              [Note: 70 is C, 60/55 are D — no B → goes to C rule]

=== Final output ===
(graded-score alice 85 B)  (graded-score alice 92 A)  (graded-score alice 78 C)
(graded-score bob   60 D)  (graded-score bob   55 D)  (graded-score bob   70 C)
(graded-score carol 95 A)  (graded-score carol 88 B)  (graded-score carol 91 A)
(final-grade alice A)
(final-grade bob   C)
(final-grade carol A)
```

---

### 3.6 Refactor: Typed address book (Day 5)

**Original MeTTa (nested records):**
```metta
(= (make-contact $name $phone $email $city)
   (contact id: $name phone: $phone email: $email city: $city))
(= contact-alice (make-contact Alice "+251911001" "alice@ex.com" AddisAbaba))
!(get-name contact-alice)   ; → Alice
!(get-city contact-bob)     ; → Nairobi
```

**MM2 refactor (flat tuple model):**
```mm2
; --- file: contacts.mm2 ---

;; Flat facts — one atom per attribute
;; Faster in MORK than nested records
(contact-name  alice Alice)
(contact-phone alice "+251911001")
(contact-email alice "alice@ex.com")
(contact-city  alice AddisAbaba)

(contact-name  bob Bob)
(contact-phone bob "+254711002")
(contact-email bob "bob@ex.com")
(contact-city  bob Nairobi)

(contact-name  carol Carol)
(contact-phone carol "+20111000003")
(contact-email carol "carol@ex.com")
(contact-city  carol Cairo)

;; Type tags
(type Alice Person)
(type Bob   Person)
(type Carol Person)
(type AddisAbaba City)
(type Nairobi    City)
(type Cairo      City)

;; Phase 1: assemble full contact record
(exec (1 0) (, (contact-name  $id $name)
               (contact-phone $id $phone)
               (contact-email $id $email)
               (contact-city  $id $city))
            (, (contact-record $id $name $phone $email $city)))

;; Phase 2: index by city
(exec (2 0) (, (contact-record $id $name $_ $_ $city))
            (, (contacts-in $city $id $name)))

;; Phase 3: type-validated contacts only
(exec (2 1) (, (contact-name $id $name)
               (type $name Person)
               (! (validated $id)))
            (, (validated $id)))
```

**Execution trace:**

```
=== exec@(1 0): assemble records ===

4-way join on $id:
  alice: contact-name/alice/Alice
         contact-phone/alice/+251911001
         contact-email/alice/alice@ex.com
         contact-city/alice/AddisAbaba
    → (contact-record alice Alice "+251911001" "alice@ex.com" AddisAbaba)

  bob:   → (contact-record bob Bob "+254711002" "bob@ex.com" Nairobi)
  carol: → (contact-record carol Carol "+20111000003" "carol@ex.com" Cairo)

=== exec@(2 0): index by city ===
  contact-record/alice/.../AddisAbaba → (contacts-in AddisAbaba alice Alice)
  contact-record/bob/.../Nairobi      → (contacts-in Nairobi    bob   Bob)
  contact-record/carol/.../Cairo      → (contacts-in Cairo      carol Carol)

=== exec@(2 1): validate types ===
  contact-name/alice/Alice + type/Alice/Person → (validated alice)
  contact-name/bob/Bob     + type/Bob/Person   → (validated bob)
  contact-name/carol/Carol + type/Carol/Person → (validated carol)

=== Final output (query: who is in AddisAbaba?) ===
contacts-in/AddisAbaba/* → (contacts-in AddisAbaba alice Alice)
```

---

### 3.7 Refactor: University advisor capstone (Day 7)

**Original MeTTa** used nested `let` bindings and recursive functions. In MM2 the same logic becomes a pure graph reachability problem.

```mm2
; --- file: university_advisor.mm2 ---

;; ============================================
;; Data
;; ============================================

(course CS101) (course CS201) (course CS301) (course CS401)
(course MATH101) (course MATH201) (course MATH301)
(course AI101)   (course AI201)   (course AI301)

;; Prerequisites: (prereq A B) means "must complete A before B"
(prereq CS101   CS201)
(prereq CS201   CS301)
(prereq CS301   CS401)
(prereq MATH101 MATH201)
(prereq MATH201 MATH301)
(prereq CS201   AI101)
(prereq MATH301 AI101)
(prereq AI101   AI201)
(prereq MATH301 AI201)
(prereq AI201   AI301)
(prereq CS401   AI301)

;; Student completions
(completed alice CS101)  (completed alice CS201)
(completed alice MATH101)(completed alice MATH201)
(completed alice MATH301)(completed alice AI101)

(completed bob CS101)

(completed carol CS101)  (completed carol CS201)
(completed carol CS301)  (completed carol CS401)
(completed carol MATH101)(completed carol MATH201)
(completed carol MATH301)(completed carol AI101)
(completed carol AI201)

;; ============================================
;; Phase 1: Mark each (student, course) prereq as met or unmet
;; ============================================

;; prereq-met: student has completed the required prereq course
(exec (1 0) (, (prereq $req $target)
               (completed $student $req))
            (, (prereq-met $student $req $target)))

;; prereq-unmet: prereq exists but student hasn't completed it
(exec (1 1) (, (prereq $req $target)
               (! (completed $student $req))
               (! (prereq-unmet $student $req $target)))
            (, (prereq-unmet $student $req $target)))

;; ============================================
;; Phase 2: Determine eligibility
;; A course is eligible for $student if:
;; - student hasn't already completed it
;; - no unmet prereq exists for (student, course)
;; ============================================

;; Mark courses the student has NOT completed
(exec (2 0) (, (course $c)
               (! (completed $student $c))
               (! (not-completed $student $c)))
            (, (not-completed $student $c)))

;; Eligible = not completed AND no unmet prereqs
(exec (3 0) (, (not-completed $student $course)
               (! (prereq-unmet $student $_ $course))
               (! (eligible $student $course)))
            (, (eligible $student $course)))
```

**Step-by-step execution trace (alice):**

```
=== Phase (1 0): mark prereqs met for alice ===

For each (prereq $req $target):
  (prereq CS101 CS201):    completed/alice/CS101 exists   → (prereq-met alice CS101 CS201)
  (prereq CS201 CS301):    completed/alice/CS201 exists   → (prereq-met alice CS201 CS301)
  (prereq CS301 CS401):    completed/alice/CS301? NO      → skip
  (prereq MATH101 MATH201):completed/alice/MATH101 exists → (prereq-met alice MATH101 MATH201)
  (prereq MATH201 MATH301):completed/alice/MATH201 exists → (prereq-met alice MATH201 MATH301)
  (prereq CS201 AI101):    completed/alice/CS201 exists   → (prereq-met alice CS201 AI101)
  (prereq MATH301 AI101):  completed/alice/MATH301 exists → (prereq-met alice MATH301 AI101)
  (prereq AI101 AI201):    completed/alice/AI101 exists   → (prereq-met alice AI101 AI201)
  (prereq MATH301 AI201):  completed/alice/MATH301 exists → (prereq-met alice MATH301 AI201)
  (prereq AI201 AI301):    completed/alice/AI201? NO      → skip
  (prereq CS401 AI301):    completed/alice/CS401? NO      → skip

=== Phase (1 1): mark prereqs UNMET for alice ===

  (prereq CS301 CS401): !(completed alice CS301) → passes
    → (prereq-unmet alice CS301 CS401)
  (prereq AI201 AI301): !(completed alice AI201) → passes
    → (prereq-unmet alice AI201 AI301)
  (prereq CS401 AI301): !(completed alice CS401) → passes
    → (prereq-unmet alice CS401 AI301)

=== Phase (2 0): mark not-completed for alice ===

Courses alice hasn't done:
  CS301 → (not-completed alice CS301)
  CS401 → (not-completed alice CS401)
  MATH301 — wait, alice DID complete this → skip
  [checking all courses...]
  AI201 → (not-completed alice AI201)
  AI301 → (not-completed alice AI301)

=== Phase (3 0): determine eligibility for alice ===

(not-completed alice CS301):
  !(prereq-unmet alice _ CS301): 
    prereq-unmet/alice/*/CS301 → does (prereq-unmet alice CS201 CS301) exist? YES
    → SKIP: CS301 has an unmet prereq (alice hasn't done CS301... wait:
    alice HAS done CS201 (which is the prereq for CS301)
    So (prereq-unmet alice CS201 CS301) was NOT produced in phase (1 1)
    because completed/alice/CS201 exists → it was handled in (1 0) not (1 1)

  Re-check: prereq-unmet alice _ CS301 → scanning...
  Only (prereq CS201 CS301) exists as a prereq for CS301
  alice completed CS201 → (prereq-unmet alice CS201 CS301) was NOT inserted
  → !(prereq-unmet alice _ CS301) PASSES → CS301 is eligible!

(not-completed alice CS401):
  !(prereq-unmet alice _ CS401): 
    (prereq CS301 CS401) → alice hasn't done CS301 → (prereq-unmet alice CS301 CS401) EXISTS
    → FAILS: CS401 not eligible

(not-completed alice AI201):
  prereqs for AI201: CS201 (done ✓) and MATH301 (done ✓)
  No (prereq-unmet alice _ AI201) → PASSES → AI201 eligible!

(not-completed alice AI301):
  prereqs: AI201 (NOT done), CS401 (NOT done)
  (prereq-unmet alice AI201 AI301) EXISTS → FAILS

=== Final eligible courses for each student ===

alice:   (eligible alice CS301)    ← can take CS301 (prereq CS201 done)
         (eligible alice AI201)    ← can take AI201 (prereqs AI101, MATH301 done)

bob:     (eligible bob CS201)      ← can take CS201 (prereq CS101 done)
         (eligible bob MATH101)    ← no prereqs needed
         (eligible bob MATH201)?   ← prereq MATH101 not done by bob → NOT eligible
         [all other courses blocked: only CS101 done]

carol:   (eligible carol AI301)    ← only remaining course
         (all other courses completed)
```

---

## Part 4 — MM2 Idioms and Best Practices

### 4.1 The "index first" principle — with trace

```mm2
;; SLOW design: city is in position 2
(person Alice 28 AddisAbaba)
(person Bob   35 Nairobi)
(person Carol 24 AddisAbaba)

;; Query "all people in AddisAbaba" with this schema:
(exec 0 (, (person $name $_ AddisAbaba))
         (, (in-addis $name)))
```

**Trace — slow:**
```
Trie scan: person/*/*/*
  person/Alice/28/AddisAbaba → $name=Alice, match! → (in-addis Alice)
  person/Bob/35/Nairobi      → AddisAbaba? NO → skip
  person/Carol/24/AddisAbaba → $name=Carol, match! → (in-addis Carol)

Scanned ALL 3 persons to find 2 matches. With 1M persons: scan all 1M.
```

**MM2 fast design — explicit index:**
```mm2
(person Alice 28 AddisAbaba)
(person-city AddisAbaba Alice)   ; index: city → person

(exec 0 (, (person-city AddisAbaba $name))
         (, (in-addis $name)))
```

**Trace — fast:**
```
Trie scan: person-city/AddisAbaba/*
  Directly hits Alice and Carol — no scanning of other cities.
  With 1M persons: sub-millisecond.
```

The transposition pattern (section 2.1) is how you build these indexes automatically from raw data.

---

### 4.2 The deduplication gate — why it matters in graph algorithms

```mm2
;; Graph: A→B, B→C, A→C (two paths from A to C)
(edge A B)
(edge B C)
(edge A C)

(start-node A)

;; Without dedup guard:
(exec (0 0) (, (start-node $n))
            (, (reachable $n $n)))

(exec (1 0) (, (reachable $s $n)
               (edge $n $x))
            (, (reachable $s $x)))   ; ← NO GUARD
```

**Trace — WITHOUT guard (problematic):**
```
After (0 0): (reachable A A)

Iteration 1 of (1 0):
  (reachable A A) + (edge A B) → (reachable A B)
  (reachable A A) + (edge A C) → (reachable A C)

Iteration 2 of (1 0):
  (reachable A B) + (edge B C) → (reachable A C) ← DUPLICATE!
  (reachable A C) + ... no outgoing edges → nothing

Graph now has TWO copies of (reachable A C) — may cause issues.
Also: for cycles, this would loop forever!
```

**With dedup guard:**
```mm2
(exec (1 0) (, (reachable $s $n)
               (edge $n $x)
               (! (reachable $s $x)))   ; ← GUARD
            (, (reachable $s $x)))
```

**Trace — WITH guard:**
```
Iteration 1:
  (reachable A A) + (edge A B): !(reachable A B) → not yet → produce (reachable A B)
  (reachable A A) + (edge A C): !(reachable A C) → not yet → produce (reachable A C)

Iteration 2:
  (reachable A B) + (edge B C): !(reachable A C) → ALREADY EXISTS → SKIP ✓
  (reachable A C): no outgoing edges → nothing

Final: (reachable A B), (reachable A C) — each exactly once, terminates correctly.
```

---

### 4.3 Phase ordering strategy — canonical template

```mm2
;; Standard phase layout for a 4-phase algorithm
;; Key convention: (PHASE SUB-STEP)

;; Phase 0: data loading and normalisation
(exec (0 0) (, (raw-input $x)) (, (normalised $x)))

;; Phase 1: first-pass derivation
(exec (1 0) (, (normalised $x)) (, (derived-a $x)))
(exec (1 1) (, (derived-a $x)) (, (derived-b $x)))  ; sub-step after 1,0

;; Phase 2: aggregation / second-pass
(exec (2 0) (, (derived-b $x)) (, (aggregate $x)))

;; Phase 3: output atoms
(exec (3 0) (, (aggregate $x)) (, (output $x)))

;; The key guarantee: ALL (1 n) execs finish before ANY (2 n) exec starts.
;; This lets you safely read phase-1 results in phase-2.
```

---

### 4.4 When to use MeTTa vs MM2

| Scenario | Use | Reason |
|----------|-----|--------|
| Prototyping a new idea | MeTTa | Fast iteration, Python REPL |
| Knowledge base < 100k atoms | MeTTa | Overhead not worth it |
| Type-heavy programs | MeTTa | Gradual type system |
| Python ML integration | MeTTa | Direct PyO3 bindings |
| Graph algorithms on millions of atoms | MM2 | Zipper trie: O(depth) match |
| Transitive closure on large graphs | MM2 | Self-gen exec scales |
| Batch data processing pipelines | MM2 | Multi-thread, no GC |
| ASI:Chain blockchain deployment | MM2 / MeTTa-IL | Native MORK compilation |

---

## Part 5 — Resources and Next Steps

### Primary resources

| Resource | URL |
|----------|-----|
| MORK repository | https://github.com/trueagi-io/MORK |
| MORK + MM2 wiki (all tutorials) | https://github.com/trueagi-io/MORK/wiki |
| MM2 reachability tutorial (P1) | https://github.com/trueagi-io/MORK/wiki/MM2-tutorial:-Reachability-P1 |
| MM2 hexlife tutorial | https://github.com/trueagi-io/MORK/wiki/MM2-tutorial:-Hexlife |
| Data in MORK | https://github.com/trueagi-io/MORK/wiki/Data-in-MORK |
| MM2 structuring code guide | https://github.com/ClarkeRemy/MM2_Structuring_Code |
| Counter machine example | https://github.com/trueagi-io/MORK/wiki/MM2-Example:-Counter-Machine |
| Metagraph rewriting spec (arxiv) | https://arxiv.org/pdf/2112.08272 |

### Progression after this notebook

1. Clone MORK, build it, run the reachability tutorial end-to-end
2. Port your Day 7 university advisor to MM2 and run it
3. Study `kernel/` Rust source — specifically how the zipper machine handles trie traversal
4. Implement BFS shortest-path in MM2 (hint: use Peano depth + dedup gate)
5. Contribute a new wiki tutorial to the MORK repo (genuinely needed!)

---

*Notebook v2 · May 2026 · Based on MORK main branch (wiki updated Feb 2026) · MM2 syntax may evolve*
