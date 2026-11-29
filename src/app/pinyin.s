# App-private Linux Pinyin. LibIME returns UTF-8 for the existing composition UI.
.include "rhun.inc"

.bss
.p2align 3
.globl pinyin_engine                 # also used by the native IME ownership test
pinyin_engine: .quad 0
pinyin_target: .quad 0
pinyin_chinese: .long 0
.data
pinyin_focus: .long -1
pinyin_host_mode: .long -1           # -1 unavailable, 0 English, 1 Chinese
.section .rodata
pinyin_self: .asciz "/proc/self/exe"
pinyin_failed: .asciz "Inline Chinese input unavailable; normal keyboard input restored."
pinyin_on: .asciz "Chinese Pinyin input on. Shortcut: Keyboard Shortcuts > Input."
pinyin_off: .asciz "English input on. Shortcut: Keyboard Shortcuts > Input."
pinyin_available: .asciz "Chinese Pinyin input ready. WSL input mode follows Settings > Editor."
pinyin_following: .asciz "Input mode follows Windows. Disable Follow Windows input mode to use rhun input shortcuts."
pinyin_unknown: .asciz "unknown"
pinyin_host_label: .asciz " host_mode="
pinyin_mode_label: .asciz " private_mode="

.text
.ifndef WINDOWS
.ifndef MACOS

# Keep an assembly-only Linux build and the syscall-only test executables usable.
.weak rhun_pinyin_open, rhun_pinyin_close, rhun_pinyin_reset
.weak rhun_pinyin_key, rhun_pinyin_select, rhun_pinyin_view

# Layout of struct rhun_pinyin_update in runtime/ime/libime.h (Linux x86-64).
.equ PU_preedit, 0
.equ PU_preedit_length, 8
.equ PU_rows, 16
.equ PU_rows_length, 24
.equ PU_commit, 32
.equ PU_commit_length, 40
.equ PU_selected, 48
.equ PU_SIZE, 64                   # include padding for stack alignment
.equ PU_TEXT_LIMIT, 4096

# The assembly dispatch has callers with either stack alignment. C++ requires
# a 16-byte boundary before each call, and EPILOGUE restores the caller's stack.
.macro PINYIN_FRAME size=0
    PROLOGUE \size
    and rsp, -16
.endm

FN pinyin_apply
    cmp dword ptr [rip + cfg_chinese_input], 0
    je pinyin_stop
    jmp pinyin_start

FN pinyin_start
    cmp dword ptr [rip + cfg_chinese_input], 0
    je 9f
    cmp qword ptr [rip + pinyin_engine], 0
    jne 9f
    PINYIN_FRAME 4096
    mov eax, OFFSET rhun_pinyin_open
    test eax, eax
    jz .Lpinyin_start_failed
    lea rdi, [rip + pinyin_self]
    mov rsi, rsp
    mov edx, 4096
    SYS SYS_readlink
    cmp rax, 4096
    jae .Lpinyin_start_failed
    mov byte ptr [rsp + rax], 0
    call config_dir
    mov rsi, rax
    mov rdi, rsp
    call rhun_pinyin_open
    test rax, rax
    jz .Lpinyin_start_failed
    mov [rip + pinyin_engine], rax
    call pinyin_clear_panel
    call pinyin_tick
    lea rdi, [rip + pinyin_available]
    call app_toast
    EPILOGUE
.Lpinyin_start_failed:
    lea rdi, [rip + pinyin_failed]
    call app_toast
    EPILOGUE
9:  ret

# Reset on target changes before delivering keys or pointer selections, and on
# ticks so a focus change dismisses the popup even without another key.
FN pinyin_tick
    cmp qword ptr [rip + pinyin_engine], 0
    je 9f
    PINYIN_FRAME
    mov r12d, -1
    xor r13d, r13d
    cmp dword ptr [rip + g_win_focused], 0
    je 3f
    call palette_is_secret
    test eax, eax
    jnz 3f
    call focused_field
    test rax, rax
    jnz 1f
    mov eax, [rip + g_focus]
    cmp eax, FOCUS_EDITOR
    je 1f
    cmp eax, FOCUS_TERMINAL
    jne 3f
1:  call ime_target_identity
    test rax, rax
    jz 3f
    mov r13, rax
    mov r12d, [rip + g_focus]
3:  cmp r12d, [rip + pinyin_focus]
    jne 4f
    cmp r13, [rip + pinyin_target]
    je 5f
4:  mov [rip + pinyin_focus], r12d
    mov [rip + pinyin_target], r13
    call pinyin_cancel
5:  call pinyin_observed_mode
    test eax, eax
    js 8f
    cmp eax, [rip + pinyin_chinese]
    je 8f
    mov [rip + pinyin_chinese], eax
    call pinyin_cancel
8:  EPILOGUE
9:  ret

# pinyin_key(keysym, unicode, mods) -> 1 consumed, 0 continue physical dispatch.
FN pinyin_key
    cmp qword ptr [rip + pinyin_engine], 0
    je 9f
    PINYIN_FRAME
    mov r12d, edi
    mov r13d, edx
    call pinyin_tick
    cmp dword ptr [rip + pinyin_focus], -1
    je 8f
    mov edi, r12d
    mov esi, r13d
    call keys_lookup
    lea rcx, [rip + cmd_toggle_chinese]
    cmp rax, rcx
    je 8f
    lea rcx, [rip + keys_chord_start]
    cmp rax, rcx
    je 8f
    # Ctrl+Space was the private engine's built-in toggle.
    cmp r12d, ' '
    jne 1f
    cmp r13d, MOD_CTRL
    jne 1f
    call pinyin_observed_mode
    test eax, eax
    jns 8f
    call cmd_toggle_chinese
    jmp 2f
1:  cmp dword ptr [rip + pinyin_chinese], 0
    je 8f
    mov rdi, [rip + pinyin_engine]
    mov esi, r12d
    mov edx, r13d
    call rhun_pinyin_key
    test eax, eax
    jz 8f
    call pinyin_publish
2:  mov eax, 1
    EPILOGUE
8:  xor eax, eax
    EPILOGUE
9:  xor eax, eax
    ret

FN pinyin_select
    cmp qword ptr [rip + pinyin_engine], 0
    je 8f
    PINYIN_FRAME
    mov ebx, edi
    call pinyin_tick
    cmp dword ptr [rip + pinyin_focus], -1
    je 9f
    cmp dword ptr [rip + pinyin_chinese], 0
    je 9f
    mov rdi, [rip + pinyin_engine]
    mov esi, ebx
    call rhun_pinyin_select
    test eax, eax
    jz 9f
    call pinyin_publish
9:  EPILOGUE
8:  ret

pinyin_publish:
    PINYIN_FRAME PU_SIZE + PU_TEXT_LIMIT
    mov rdi, [rip + pinyin_engine]
    mov rsi, rsp
    call rhun_pinyin_view
    mov rdi, [rsp + PU_preedit]
    mov rsi, [rsp + PU_preedit_length]
    call ime_set_preedit
    mov rdi, [rsp + PU_rows]
    mov rsi, [rsp + PU_rows_length]
    mov edx, [rsp + PU_selected]
    call ime_candidates_set
    mov rbx, [rsp + PU_commit_length]
    test rbx, rbx
    jz 9f
    cmp rbx, PU_TEXT_LIMIT
    ja 9f
    # Dispatch can change focus or disable Pinyin while processing the text.
    lea rdi, [rsp + PU_SIZE]
    mov rsi, [rsp + PU_commit]
    mov rdx, rbx
    call memcpy
    lea rdi, [rsp + PU_SIZE]
    mov rsi, rbx
    call app_on_text
9:  EPILOGUE

FN pinyin_cancel
    mov rdi, [rip + pinyin_engine]
    test rdi, rdi
    jz 9f
    PINYIN_FRAME
    call rhun_pinyin_reset
    call pinyin_clear_panel
    EPILOGUE
9:  ret

pinyin_clear_panel:
    PROLOGUE
    call ime_clear
    call ime_candidates_clear
    EPILOGUE

FN pinyin_stop
    xor edi, edi
    xchg rdi, [rip + pinyin_engine]
    test rdi, rdi
    jz 9f
    PINYIN_FRAME
    call rhun_pinyin_close
    mov dword ptr [rip + pinyin_chinese], 0
    mov dword ptr [rip + pinyin_focus], -1
    mov qword ptr [rip + pinyin_target], 0
    call pinyin_clear_panel
    EPILOGUE
9:  ret

.else
FN pinyin_apply
FN pinyin_start
FN pinyin_stop
FN pinyin_tick
FN pinyin_cancel
FN pinyin_select
    ret
FN pinyin_key
    xor eax, eax
    ret
.endif
.else
FN pinyin_apply
FN pinyin_start
FN pinyin_stop
FN pinyin_tick
FN pinyin_cancel
FN pinyin_select
    ret
FN pinyin_key
    xor eax, eax
    ret
.endif

FN pinyin_active
FN pinyin_owns_input
    xor eax, eax
    cmp qword ptr [rip + pinyin_engine], 0
    setne al                   # suppress native IMEs in both Chinese and English
    ret

FN cmd_toggle_chinese
    cmp qword ptr [rip + pinyin_engine], 0
    jne 1f
    lea rdi, [rip + pinyin_failed]
    jmp app_toast
1:  PROLOGUE
    call pinyin_observed_mode
    lea rdi, [rip + pinyin_following]
    test eax, eax
    jns 2f
    xor dword ptr [rip + pinyin_chinese], 1
    call pinyin_cancel
    lea rdi, [rip + pinyin_off]
    cmp dword ptr [rip + pinyin_chinese], 0
    je 2f
    lea rdi, [rip + pinyin_on]
2:  call app_toast
    EPILOGUE

pinyin_observed_mode:
    mov eax, -1
    cmp dword ptr [rip + cfg_chinese_follow_host], 0
    je 1f
    mov eax, [rip + pinyin_host_mode]
1:  ret

# Absolute mode supplied by the read-only WSL host observer.
FN pinyin_follow_host
    mov [rip + pinyin_host_mode], edi
    jmp pinyin_tick

FN pinyin_host_dump
    PROLOGUE
    mov rbx, rdi
    lea rsi, [rip + pinyin_host_label]
    call sb_push_cstr
    call pinyin_observed_mode
    mov rdi, rbx
    movsxd rsi, eax
    call pinyin_dump_mode
    mov rdi, rbx
    lea rsi, [rip + pinyin_mode_label]
    call sb_push_cstr
    call pinyin_observed_mode
    test eax, eax
    js 1f
    cmp qword ptr [rip + pinyin_engine], 0
    je 2f
    mov eax, [rip + pinyin_chinese]
    jmp 1f
2:
    mov eax, -1
1:  mov rdi, rbx
    movsxd rsi, eax
    call pinyin_dump_mode
    EPILOGUE

pinyin_dump_mode:
    test rsi, rsi
    jns sb_push_u64
    lea rsi, [rip + pinyin_unknown]
    jmp sb_push_cstr
