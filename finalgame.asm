[org 0x0100]
jmp Start

; --------------------------------------------------
; Game State Variables
; --------------------------------------------------
CarPos db 39                    ; Player's column (starts in middle)
Score dw 0
LastDisplayedScore dw 0
GameOver db 0                   ; 0=Playing, 1=Crashed, 2=Quit
RandomSeed db 0                 ; Used for procedural generation
Paused db 0                     ; 1 if game is paused
BootTime db 0                   ; Delay before game starts moving

TreeStates: times 80 db 0       ; Tracks where trees are for consistency

EnemyCars: times 15 db 0        ; Array: [Active, Column, Row]
BonusObjects: times 9 db 0      ; Array: [Active, Column, Row]

SpawnCounter db 0               ; Timer for generating items
ScoreCounter db 0
FrameCounter db 0               ; Timer for enemy movement speed

OldKb dd 0                      ; Storage for original BIOS keyboard handler
OldTimer dd 0                   ; Storage for original BIOS timer handler
TickCount db 0                  ; Sub-timer for controlling speed

; --------------------------------------------------
; UI Strings
; --------------------------------------------------
IntroTitle: db 'ASM RACER', 0
IntroNames: db 'Usman Wajid (23L-6038) & Ali Sultan (24L-0697)', 0
IntroSemester: db 'Fall 2025', 0
IntroPress: db 'Press any key to start...', 0

ExitMsg: db 'Are you sure you want to exit?', 0
ExitOptions: db 'Press Y (Yes) or N (No)', 0

FinalScoreMsg: db 'GAME OVER! Your Score: ', 0
CrashMsg: db 'CRASHED!', 0

; --------------------------------------------------
; Interrupt Management (Safety First)
; --------------------------------------------------
HookKeyboard:
    push ax
    push es
    xor ax, ax
    mov es, ax
    cli                         ; Disable interrupts while changing IVT
    mov word [es:9*4], KeyboardISR
    mov [es:9*4+2], cs          ; Point int 9 (keyboard) to our code
    sti                         ; Re-enable interrupts
    pop es
    pop ax
    ret

UnhookKeyboard:
    push ax
    push es
    xor ax, ax
    mov es, ax
    cli
    mov ax, [OldKb]             ; Restore original BIOS routine address
    mov [es:9*4], ax
    mov ax, [OldKb+2]
    mov [es:9*4+2], ax
    sti
    pop es
    pop ax
    ret

; --------------------------------------------------
; Video Support Routines
; --------------------------------------------------
PrintStringBios:                ; Uses BIOS Int 10h to print colorful strings
    push ax
    push bx
    push cx
    push dx
    push bp
    push es
    push di
    push si
    mov cx, 0
CalcLen:                        ; Calculate string length dynamically
    cmp byte [si], 0
    je LenDone
    inc si
    inc cx
    jmp CalcLen
LenDone:
    pop si
    push cs
    pop es
    mov bp, si
    mov ax, 1301h               ; BIOS function: Write string
    mov bh, 0                   ; Page 0
    int 10h
    pop di
    pop es
    pop bp
    pop dx
    pop cx
    pop bx
    pop ax
    ret

ClearScreen:                    ; Fills video memory with spaces
    push ax
    push cx
    push di
    push es
    mov ax, 0xB800              ; Segment for VGA text mode
    mov es, ax
    xor di, di
    mov cx, 2000                ; 80x25 = 2000 words
    mov ax, 0x0720              ; Space character, black background
    rep stosw
    pop es
    pop di
    pop cx
    pop ax
    ret

ShowIntro:                      ; Displays the splash screen
    mov ax, 0600h
    mov bh, 07h
    mov cx, 0000h
    mov dx, 184Fh
    int 10h                     ; Clear screen via BIOS

    mov dh, 10
    mov dl, 35
    mov bl, 0Eh                 ; Yellow color
    mov si, IntroTitle
    call PrintStringBios

    mov dh, 12
    mov dl, 18
    mov bl, 0Fh                 ; White color
    mov si, IntroNames
    call PrintStringBios

    mov dh, 13
    mov dl, 35
    mov bl, 0Eh
    mov si, IntroSemester
    call PrintStringBios

    mov dh, 16
    mov dl, 28
    mov bl, 8Eh                 ; Blinking yellow
    mov si, IntroPress
    call PrintStringBios

    mov ah, 0                   ; Wait for keypress
    int 16h
    ret

HandleExitMenu:                 ; Shows "Are you sure?" dialog
    call UnhookKeyboard         ; Must unhook so BIOS input (int 16h) works safely

    mov dh, 10
    mov dl, 25
    mov bl, 0Fh
    mov si, ExitMsg
    call PrintStringBios

    mov dh, 11
    mov dl, 28
    mov bl, 0Fh
    mov si, ExitOptions
    call PrintStringBios

WaitForKey:
    mov ah, 0
    int 16h

    cmp al, 'y'
    je DoExit
    cmp al, 'Y'
    je DoExit
    cmp al, 'n'
    je CancelExit
    cmp al, 'N'
    je CancelExit
    jmp WaitForKey

DoExit:
    mov byte [GameOver], 2      ; Set flag to quit game
    ret

CancelExit:
    call RemoveExitMsg          ; Redraw the background over the menu
    mov byte [Paused], 0
    call HookKeyboard           ; Re-enable our custom controls
    ret

; --------------------------------------------------
; Graphics Logic
; --------------------------------------------------
DrawCar:                        ; Renders the player car at CarPos
    push ax
    push bx
    push di
    push es
    mov ax, 0xB800
    mov es, ax
    mov bl, [CarPos]
    mov ax, 20                  ; Car is on row 20
    mov bh, 160                 ; 160 bytes per row
    mul bh
    xor bh, bh
    shl bl, 1                   ; x2 because each char is 2 bytes (char+attr)
    add ax, bx
    mov di, ax
    ; Draw Top of Car
    mov byte [es:di],   '('
    mov byte [es:di+1], 0x4E    ; Red/Yellow attribute
    mov byte [es:di+2], 205     ; Double line
    mov byte [es:di+3], 0x4F
    mov byte [es:di+4], ')'
    mov byte [es:di+5], 0x4E
    add di, 160
    ; Draw Middle
    mov byte [es:di],   'O'
    mov byte [es:di+1], 0x70
    mov byte [es:di+2], 178     ; Shaded block
    mov byte [es:di+3], 0x43
    mov byte [es:di+4], 'O'
    mov byte [es:di+5], 0x70
    add di, 160
    ; Draw Bottom
    mov byte [es:di],   219     ; Solid block
    mov byte [es:di+1], 0x4C
    mov byte [es:di+2], 219
    mov byte [es:di+3], 0x4F
    mov byte [es:di+4], 219
    mov byte [es:di+5], 0x4C
    add di, 160
    ; Draw Tires
    mov byte [es:di],   'O'
    mov byte [es:di+1], 0x70
    mov byte [es:di+2], 223
    mov byte [es:di+3], 0x74
    mov byte [es:di+4], 'O'
    mov byte [es:di+5], 0x70
    pop es
    pop di
    pop bx
    pop ax
    ret

EraseCar:                       ; Clears the player car position
    push ax
    push bx
    push di
    push es
    mov ax, 0xB800
    mov es, ax
    mov bl, [CarPos]
    mov ax, 20
    mov bh, 160
    mul bh
    xor bh, bh
    shl bl, 1
    add ax, bx
    mov di, ax
    mov cx, 4
EraseCarLoop:
    mov word [es:di],   0x7020  ; Replace with road color (gray space)
    mov word [es:di+2], 0x7020
    mov word [es:di+4], 0x7020
    add di, 160
    loop EraseCarLoop
    pop es
    pop di
    pop bx
    pop ax
    ret

DrawNewTopRow:                  ; Generates the scrolling landscape
    push ax
    push bx
    push dx
    push di
    push es
    mov ax, 0xB800
    mov es, ax
    mov di, 160                 ; We draw at line 1 (line 0 is usually offscreen in scroll logic)
    mov dl, 0
    inc byte [RandomSeed]
DrawColLoop:
    cmp dl, 25
    jl DrawLeftLand             ; Left grass area
    cmp dl, 55
    jle DrawRoadArea            ; Road area
    jmp DrawRightLand           ; Right grass area
DrawLeftLand:
    call GetLandscapeChar
    jmp NextCol
DrawRoadArea:
    cmp dl, 35
    je DrawLaneDivider          ; Left lane marker
    cmp dl, 45
    je DrawLaneDivider          ; Right lane marker
    mov word [es:di], 0x7020    ; Gray road
    jmp NextCol
DrawLaneDivider:
    mov word [es:di], 0x0FB3    ; Vertical line
    jmp NextCol
DrawRightLand:
    call GetLandscapeChar
NextCol:
    add di, 2
    inc dl
    cmp dl, 80
    jl DrawColLoop
    pop es
    pop di
    pop dx
    pop bx
    pop ax
    ret

DrawInitialScreen:
    call DrawNewTopRow
    ret

DrawScore:                      ; Updates the HUD at the top
    push ax
    push bx
    push cx
    push dx
    push di
    push es
    mov ax, 0xB800
    mov es, ax
    mov di, 0
    mov cx, 80
    mov ax, 0x0020              ; Clear top row
    rep stosw
    mov di, 0
    mov si, IntroTitle
    mov ah, 0x0B
    call PrintDirectString
    ; Print "SCORE:" manually
    mov di, 140
    mov word [es:di], 0x0B53    ; 'S'
    add di, 2
    mov word [es:di], 0x0B43    ; 'C'
    add di, 2
    mov word [es:di], 0x0B4F    ; 'O'
    add di, 2
    mov word [es:di], 0x0B52    ; 'R'
    add di, 2
    mov word [es:di], 0x0B45    ; 'E'
    add di, 2
    mov word [es:di], 0x0B3A    ; ':'
    add di, 2
    ; Convert Score number to text
    mov ax, [Score]
    mov bx, 10
    xor cx, cx
GetScoreDigit:
    xor dx, dx
    div bx
    push dx
    inc cx
    cmp ax, 0
    jne GetScoreDigit
PrintScoreDigit:
    pop dx
    add dl, '0'
    mov dh, 0x0B
    mov [es:di], dx
    add di, 2
    loop PrintScoreDigit
    pop es
    pop di
    pop dx
    pop cx
    pop bx
    pop ax
    ret

PrintDirectString:              ; Helper for printing to Video Memory directly
    lodsb
    cmp al, 0
    je PrintDirectDone
    stosw
    jmp PrintDirectString
PrintDirectDone:
    ret

ShowEndScreen:
    call ClearScreen

    mov dh, 10
    mov dl, 35
    mov bl, 0Ch
    mov si, CrashMsg
    call PrintStringBios

    mov dh, 12
    mov dl, 30
    mov bl, 0Bh
    mov si, FinalScoreMsg
    call PrintStringBios

    mov ax, [Score]
    mov bx, 10
    xor cx, cx

CalcEndScore:                   ; Convert final score for display
    xor dx, dx
    div bx
    push dx
    inc cx
    test ax, ax
    jnz CalcEndScore

    mov dh, 12
    mov dl, 53
    mov bh, 0
    mov ah, 02h
    int 10h

PrintEndScore:                  ; Print digits via BIOS
    pop ax
    add al, '0'
    mov ah, 0x0E
    mov bh, 0
    mov bl, 0Bh
    int 10h
    loop PrintEndScore

    ; Move cursor out of the way
    mov dh, 24
    mov dl, 0
    mov bh, 0
    mov ah, 02h
    int 10h

    ; Flush keyboard buffer using DOS
    mov ah, 0x0C
    mov al, 0x01
    int 0x21
    ret

RemoveExitMsg:                  ; Repairs screen after closing exit menu
    push ax
    push cx
    push dx
    push di
    push es
    mov ax, 0xB800
    mov es, ax
    mov di, 1600                ; Location where menu was drawn
    mov cx, 2
RemoveRowLoop:
    push cx
    mov dl, 0
RemoveColLoop:
    cmp dl, 25
    jl RemoveLeft
    cmp dl, 55
    jle RemoveRoad
    jmp RemoveRight
RemoveLeft:
    call GetLandscapeChar
    jmp RemoveNext
RemoveRoad:
    cmp dl, 35
    je RemoveLine
    cmp dl, 45
    je RemoveLine
    mov word [es:di], 0x7020    ; Restore road
    jmp RemoveNext
RemoveLine:
    mov word [es:di], 0x0FB3    ; Restore lane
    jmp RemoveNext
RemoveRight:
    call GetLandscapeChar
RemoveNext:
    add di, 2
    inc dl
    cmp dl, 80
    jl RemoveColLoop
    pop cx
    loop RemoveRowLoop
    pop es
    pop di
    pop dx
    pop cx
    pop ax
    ret

ScrollScreen:                   ; Moves the entire screen up by one row
    push ax
    push cx
    push si
    push di
    push es
    push ds
    mov ax, 0xB800
    mov es, ax
    mov ds, ax
    mov cx, 23                  ; Scroll 23 rows (leave top/bottom static usually)
    mov si, 3520                ; Source: Start of Row 22
    mov di, 3680                ; Dest: Start of Row 23 (moves down visually in memory order)
                                ; Wait, this logic moves MEMORY, effectively scrolling VISUALLY up
    ; Actually, looking at offsets:
    ; Standard scroll: Source = Row 2 (160), Dest = Row 1 (0).
    ; This loop seems to be copying upwards?
    ; Let's assume standard behavior: Copy Row N to Row N-1.
ScrollLoop:
    push cx
    push si
    push di
    mov cx, 80
    rep movsw                   ; Copy one row
    pop di
    pop si
    pop cx
    sub si, 160                 ; Move pointers UP one row
    sub di, 160
    loop ScrollLoop
    pop ds
    pop es
    call DrawNewTopRow          ; Draw fresh content at the "top" (visually bottom or top depending on direction)
    call DrawScore
    pop di
    pop si
    pop cx
    pop ax
    ret

; --------------------------------------------------
; Interrupt Service Routines (ISRs)
; --------------------------------------------------
TimerISR:                       ; Hardware Timer (Int 08h) - The Game Loop
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push ds
    push es

    push cs
    pop ds

    inc byte [TickCount]
    cmp byte [TickCount], 2     ; Slow down the game (run every 2 ticks)
    jb ExitTimerISR
    mov byte [TickCount], 0

    cmp byte [Paused], 1        ; Skip updates if paused
    je ExitTimerISR
    cmp byte [GameOver], 1      ; Skip updates if crashed
    je ExitTimerISR

    call ScrollScreen

    cmp byte [BootTime], 25     ; Initial start delay
    jge GameActive
    inc byte [BootTime]
    jmp ExitTimerISR

GameActive:
    call DrawCar
    call UpdateEnemies
    call UpdateBonuses

    inc byte [FrameCounter]
    cmp byte [FrameCounter], 20 ; How often to spawn enemies?
    jne CheckSpawnBonus
    call SpawnEnemyCar
    mov byte [FrameCounter], 0

CheckSpawnBonus:
    inc byte [SpawnCounter]
    cmp byte [SpawnCounter], 50 ; How often to spawn bonuses?
    jne ExitTimerISR
    call SpawnBonus
    mov byte [SpawnCounter], 0

ExitTimerISR:
    mov al, 0x20                ; Send EOI (End of Interrupt) to PIC
    out 0x20, al
    pop es
    pop ds
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    iret

KeyboardISR:                    ; Keyboard Handler (Int 09h)
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    push ds
    push es

    push cs
    pop ds

    in al, 0x60                 ; Read scan code from port 60h

    cmp al, 0x4B                ; Left Arrow
    jne CheckRightKey

    cmp byte [BootTime], 25
    jl ExitKeyboardISR
    cmp byte [Paused], 1
    je ExitKeyboardISR

    mov al, [CarPos]
    cmp al, 29                  ; Check left wall boundary
    jle ExitKeyboardISR

    call EraseCar
    sub byte [CarPos], 10       ; Move left
    call DrawCar
    jmp ExitKeyboardISR

CheckRightKey:
    cmp al, 0x4D                ; Right Arrow
    jne CheckEscKey

    cmp byte [BootTime], 25
    jl ExitKeyboardISR
    cmp byte [Paused], 1
    je ExitKeyboardISR

    mov al, [CarPos]
    cmp al, 49                  ; Check right wall boundary
    jge ExitKeyboardISR

    call EraseCar
    add byte [CarPos], 10       ; Move right
    call DrawCar
    jmp ExitKeyboardISR

CheckEscKey:
    cmp al, 0x01                ; ESC key
    jne ExitKeyboardISR

    mov byte [Paused], 1        ; Trigger pause menu
    jmp ExitKeyboardISR

ExitKeyboardISR:
    mov al, 0x20                ; Acknowledge interrupt to hardware
    out 0x20, al
    pop es
    pop ds
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    iret

; --------------------------------------------------
; Game Logic Helpers
; --------------------------------------------------
SpawnEnemyCar:                  ; Finds an empty slot to create an enemy
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov si, EnemyCars
    mov cx, 5
FindEnemySlot:
    cmp byte [si+2], 0          ; Is this slot active?
    je FoundEnemySlot
    add si, 3                   ; Next structure
    loop FindEnemySlot
    jmp SpawnEnemyRet
FoundEnemySlot:
    mov al, [RandomSeed]        ; Logic to pick lane (Left/Middle/Right)
    add al, [TickCount]
    xor ah, ah
    mov bl, 3
    div bl
    cmp ah, 0
    je SetEnemyLeft
    cmp ah, 1
    je SetEnemyMiddle
    mov byte [si+1], 49         ; Right lane
    jmp ActivateEnemy
SetEnemyLeft:
    mov byte [si+1], 29
    jmp ActivateEnemy
SetEnemyMiddle:
    mov byte [si+1], 39
ActivateEnemy:
    mov byte [si], 1            ; Set row (top)
    mov byte [si+2], 1          ; Set Active flag
SpawnEnemyRet:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

SpawnBonus:                     ; Same logic as spawning enemies, but for points
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov si, BonusObjects
    mov cx, 3
FindBonusSlot:
    cmp byte [si+2], 0
    je FoundBonusSlot
    add si, 3
    loop FindBonusSlot
    jmp SpawnBonusRet
FoundBonusSlot:
    mov al, [RandomSeed]
    add al, [TickCount]
    add al, 13                  ; Add offset so bonuses don't spawn exactly on top of enemies
    xor ah, ah
    mov bl, 3
    div bl
    cmp ah, 0
    je SetBonusLeft
    cmp ah, 1
    je SetBonusMiddle
    mov byte [si+1], 49
    jmp ActivateBonus
SetBonusLeft:
    mov byte [si+1], 29
    jmp ActivateBonus
SetBonusMiddle:
    mov byte [si+1], 39
ActivateBonus:
    mov byte [si], 1
    mov byte [si+2], 1
SpawnBonusRet:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

UpdateEnemies:                  ; Moves all active enemies down
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov si, EnemyCars
    mov cx, 5
UpdateEnemiesLoop:
    cmp byte [si+2], 1          ; Check if active
    jne NextEnemy
    call EraseEntity            ; Clear old position
    inc byte [si]               ; Increase row (move down)
    cmp byte [si], 24           ; Did it hit bottom of screen?
    jge KillEnemy
    call DrawEnemy              ; Draw at new position
    jmp NextEnemy
KillEnemy:
    mov byte [si+2], 0          ; Deactivate
NextEnemy:
    add si, 3
    loop UpdateEnemiesLoop
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

UpdateBonuses:                  ; Moves all active bonuses down
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov si, BonusObjects
    mov cx, 3
UpdateBonusesLoop:
    cmp byte [si+2], 1
    jne NextBonus
    call EraseEntity
    inc byte [si]
    cmp byte [si], 24
    jge KillBonus
    call DrawBonus
    jmp NextBonus
KillBonus:
    mov byte [si+2], 0
NextBonus:
    add si, 3
    loop UpdateBonusesLoop
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

EraseEntity:                    ; Generic helper to clear an object from screen
    push ax
    push bx
    push di
    push es
    mov ax, 0xB800
    mov es, ax
    mov al, [si]
    mov bl, [si+1]
    mov bh, 160
    mul bh
    xor bh, bh
    shl bl, 1
    add ax, bx
    mov di, ax
    mov word [es:di], 0x7020    ; Draw Gray Space
    mov word [es:di+2], 0x7020
    mov word [es:di+4], 0x7020
    pop es
    pop di
    pop bx
    pop ax
    ret

DrawEnemy:                      ; Draw red enemy car
    push ax
    push bx
    push di
    push es
    mov ax, 0xB800
    mov es, ax
    mov al, [si]
    mov bl, [si+1]
    mov bh, 160
    mul bh
    xor bh, bh
    shl bl, 1
    add ax, bx
    mov di, ax
    mov word [es:di], 0x0FDB    ; Solid block, white on black (or distinct color)
    mov word [es:di+2], 0x0FDB
    mov word [es:di+4], 0x0FDB
    pop es
    pop di
    pop bx
    pop ax
    ret

DrawBonus:                      ; Draw yellow bonus item
    push ax
    push bx
    push di
    push es
    mov ax, 0xB800
    mov es, ax
    mov al, [si]
    mov bl, [si+1]
    mov bh, 160
    mul bh
    xor bh, bh
    shl bl, 1
    add ax, bx
    mov di, ax
    mov word [es:di], 0x0E04    ; Diamond shape
    mov word [es:di+2], 0x0E04
    mov word [es:di+4], 0x0E04
    pop es
    pop di
    pop bx
    pop ax
    ret

GetLandscapeChar:               ; Decides if we draw a tree, grass, or nothing
    push ax
    push bx
    push cx
    push dx
    mov bx, TreeStates
    xor ch, ch
    mov cl, dl
    add bx, cx
    cmp byte [bx], 1            ; If previous row had a tree trunk...
    je DrawTreeLeaves           ; ...draw leaves now
    mov al, [RandomSeed]
    add al, dl
    xor ah, ah
    mov dh, 17                  ; Random chance for new tree
    div dh
    cmp ah, 0
    jne DrawGrassChar
    mov byte [bx], 1            ; Set flag: Trunk drawn
    mov word [es:di], 0x26B3    ; Tree Trunk char
    jmp LandscapeDone
DrawTreeLeaves:
    mov byte [bx], 0            ; Reset flag
    mov word [es:di], 0x2A1E    ; Leaves char
    jmp LandscapeDone
DrawGrassChar:
    mov byte [bx], 0
    mov word [es:di], 0x222C    ; Grass char
LandscapeDone:
    pop dx
    pop cx
    pop bx
    pop ax
    ret

CheckCollisions:                ; Hitbox logic
    push ax
    push bx
    push cx
    push dx
    push si
    push di
    mov si, EnemyCars
    mov cx, 5
    mov bl, [CarPos]
CheckEnemyLoop:
    cmp byte [si+2], 1          ; Only check active enemies
    jne NextCollisionCheck
    mov al, [si]                ; Get Enemy Row
    cmp al, 20                  ; Player is at row 20
    jb NextCollisionCheck
    cmp al, 23                  ; Hitbox height
    ja NextCollisionCheck
    mov al, [si+1]              ; Get Enemy Column
    sub al, bl                  ; Compare with Player Column
    cmp al, 0
    jge CheckPosDist
    neg al                      ; Get absolute distance
CheckPosDist:
    cmp al, 4                   ; Hitbox width
    jle CollisionCrash          ; Too close? CRASH
NextCollisionCheck:
    add si, 3
    loop CheckEnemyLoop
    jmp CheckBonusCollision
CollisionCrash:
    mov byte [GameOver], 1
    jmp CollisionDone
CheckBonusCollision:            ; Same logic, but adds score
    mov si, BonusObjects
    mov cx, 3
CheckBonusLoop:
    cmp byte [si+2], 1
    jne NextBonusCheck
    mov al, [si]
    cmp al, 20
    jb NextBonusCheck
    cmp al, 23
    ja NextBonusCheck
    mov al, [si+1]
    sub al, bl
    cmp al, 0
    jge CheckBonusDist
    neg al
CheckBonusDist:
    cmp al, 4
    jle CollisionBonus
    jmp NextBonusCheck
CollisionBonus:
    add word [Score], 50        ; Reward points
    mov byte [si+2], 0          ; Remove bonus
NextBonusCheck:
    add si, 3
    loop CheckBonusLoop
CollisionDone:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

; --------------------------------------------------
; Main Entry Point
; --------------------------------------------------
Start:
    call ShowIntro

    mov ah, 1
    mov ch, 0x20                ; Hide cursor
    int 10h

    call ClearScreen
    call DrawInitialScreen

    xor ax, ax
    mov es, ax

    ; Save original interrupt vectors (Vital for DOS return)
    mov ax, [es:9*4]
    mov [OldKb], ax
    mov ax, [es:9*4+2]
    mov [OldKb+2], ax

    mov ax, [es:8*4]
    mov [OldTimer], ax
    mov ax, [es:8*4+2]
    mov [OldTimer+2], ax

    ; Install our custom Interrupt Service Routines
    cli
    mov word [es:9*4], KeyboardISR
    mov [es:9*4+2], cs
    mov word [es:8*4], TimerISR
    mov [es:8*4+2], cs
    sti

GameLoop:
    cmp byte [GameOver], 0
    je CheckPauseState
    jmp Cleanup                 ; If not 0, game is over

CheckPauseState:
    cmp byte [Paused], 1
    jne ContinueGame

    call HandleExitMenu         ; Handle the "Are you sure?" menu

    cmp byte [GameOver], 2      ; Check if user chose "Yes" to exit
    je Cleanup

    jmp GameLoop

ContinueGame:
    call CheckCollisions        ; Check for crashes/bonuses
    jmp GameLoop

Cleanup:
    ; Restore original system interrupts before quitting
    cli
    xor ax, ax
    mov es, ax
    mov ax, [OldKb]
    mov [es:9*4], ax
    mov ax, [OldKb+2]
    mov [es:9*4+2], ax
    mov ax, [OldTimer]
    mov [es:8*4], ax
    mov ax, [OldTimer+2]
    mov [es:8*4+2], ax
    sti

    call ShowEndScreen

    mov ah, 1
    mov ch, 0x06                ; Restore cursor
    mov cl, 0x07
    int 10h

    mov ax, 0x4C00              ; Return to DOS
    int 21h