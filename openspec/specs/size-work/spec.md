# size-work Specification

## Purpose
A second mate sizes every coding task before the first worker starts and splits it across workers only by disjoint file areas.

## Requirements
### Requirement: Size verdict before the first worker
WHEN a second mate takes a coding task, it SHALL load `size-work` and record a size verdict in the task note before the first worker starts.
The verdict SHALL hold the estimate, the file areas, and `ONE` or `SPLIT into N`.

Test: none, a second mate procedure in `.agents/skills/size-work/SKILL.md`

#### Scenario: Verdict recorded
- **WHEN** a second mate takes a coding task
- **THEN** the task note holds an estimate, the file areas and a verdict before any worker starts

### Requirement: Split by file area
WHEN the estimate is 13 points or more and the task has 2 or more separate file areas, the second mate SHALL start one worker per area.

#### Scenario: Large task with two areas
- **WHEN** the estimate is 20 points and the task has 2 areas with disjoint file sets
- **THEN** the second mate starts 2 workers, one per area

### Requirement: One worker for small or single-area tasks
IF the estimate is under 13 points or the task has 1 file area, THEN the second mate SHALL start one worker.

#### Scenario: Small task
- **WHEN** the estimate is 8 points and the task has 3 areas
- **THEN** the second mate starts 1 worker

#### Scenario: Single area
- **WHEN** the estimate is 20 points and the task has 1 area
- **THEN** the second mate starts 1 worker

### Requirement: Split proposal from a worker
WHEN a worker reports a split proposal, the second mate SHALL re-run the size check with it before starting more workers.

#### Scenario: Worker proposes a split
- **WHEN** the first worker reports a proposal to split its task into two areas
- **THEN** the second mate records a new size verdict before it starts a second worker

### Requirement: Coder cap
IF a split needs more than 3 coders, THEN the second mate SHALL ask the captain through the main firstmate before the 4th starts.

#### Scenario: Fourth coder
- **WHEN** a split plan needs 4 coders
- **THEN** the second mate starts at most 3 and asks the captain before the 4th
