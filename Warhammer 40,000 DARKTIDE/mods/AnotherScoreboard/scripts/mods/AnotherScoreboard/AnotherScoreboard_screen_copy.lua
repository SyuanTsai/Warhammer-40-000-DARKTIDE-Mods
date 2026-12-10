-- Copies a rectangle of the game window, as it is on screen, to the clipboard as a picture.
-- Win32 through LuaJIT's ffi (DMF's Mods.lua.ffi); on Windows ffi.C also resolves user32 and gdi32.
-- The copy is taken from the screen, so the game must be the front window or whatever covers it would
-- be in the picture; the mouse cursor is not part of a screen copy.
local ffi = Mods and Mods.lua and Mods.lua.ffi

local ScreenCopy = {}

local CF_BITMAP = 2
local SRCCOPY = 0x00CC0020
local BLACK_SAMPLES = 8

-- Declared once per game session (a mod reload keeps ffi declarations), under prefixed names so another
-- mod's declarations of the same Win32 functions cannot clash. A changed declaration needs a new marker.
local function _api()
    if not ffi or ffi.os ~= "Windows" then
        return nil
    end
    if not pcall(ffi.typeof, "as_screen_copy_v1") then
        local ok = pcall(ffi.cdef, [[
            typedef struct { int unused; } as_screen_copy_v1;
            typedef struct { int32_t x; int32_t y; } as_screen_copy_point;
            typedef struct { int32_t left; int32_t top; int32_t right; int32_t bottom; } as_screen_copy_rect;
            void *as_sc_foreground_window(void) __asm__("GetForegroundWindow");
            uint32_t as_sc_window_process(void *hwnd, uint32_t *pid) __asm__("GetWindowThreadProcessId");
            uint32_t as_sc_current_process(void) __asm__("GetCurrentProcessId");
            int as_sc_client_rect(void *hwnd, as_screen_copy_rect *rect) __asm__("GetClientRect");
            int as_sc_client_to_screen(void *hwnd, as_screen_copy_point *point) __asm__("ClientToScreen");
            void *as_sc_get_dc(void *hwnd) __asm__("GetDC");
            int as_sc_release_dc(void *hwnd, void *dc) __asm__("ReleaseDC");
            void *as_sc_create_dc(void *dc) __asm__("CreateCompatibleDC");
            void *as_sc_create_bitmap(void *dc, int w, int h) __asm__("CreateCompatibleBitmap");
            void *as_sc_select(void *dc, void *object) __asm__("SelectObject");
            int as_sc_bitblt(void *dst, int x, int y, int w, int h, void *src, int sx, int sy, uint32_t rop) __asm__("BitBlt");
            uint32_t as_sc_pixel(void *dc, int x, int y) __asm__("GetPixel");
            int as_sc_delete_dc(void *dc) __asm__("DeleteDC");
            int as_sc_delete_object(void *object) __asm__("DeleteObject");
            int as_sc_open_clipboard(void *hwnd) __asm__("OpenClipboard");
            int as_sc_empty_clipboard(void) __asm__("EmptyClipboard");
            void *as_sc_set_clipboard(uint32_t format, void *data) __asm__("SetClipboardData");
            int as_sc_close_clipboard(void) __asm__("CloseClipboard");
        ]])
        if not ok then
            return nil
        end
    end
    return ffi.C
end

-- True when every sampled pixel is black: an exclusive fullscreen game can copy as black.
local function _black(C, dc, w, h)
    for i = 0, BLACK_SAMPLES - 1 do
        for j = 0, BLACK_SAMPLES - 1 do
            local colour = C.as_sc_pixel(dc, math.floor((i + 0.5) * w / BLACK_SAMPLES),
                math.floor((j + 0.5) * h / BLACK_SAMPLES))
            if colour ~= 0 and colour ~= 0xFFFFFFFF then
                return false
            end
        end
    end
    return true
end

-- Hands the bitmap to the clipboard, which then owns it; the caller deletes it only on failure.
local function _put(C, hwnd, bitmap)
    if C.as_sc_open_clipboard(hwnd) == 0 then
        return false
    end
    local put = C.as_sc_empty_clipboard() ~= 0 and C.as_sc_set_clipboard(CF_BITMAP, bitmap) ~= nil
    C.as_sc_close_clipboard()
    return put
end

-- Copies the rectangle (x, y, w, h) of a space_w x space_h drawing space that covers the game window's
-- client area (the UI's pixel space, RESOLUTION_LOOKUP). Returns true, or false and a reason:
-- "unavailable", "not_front", "black" or "failed".
function ScreenCopy.copy(x, y, w, h, space_w, space_h)
    local C = _api()
    if not C then
        return false, "unavailable"
    end
    local hwnd = C.as_sc_foreground_window()
    local pid = ffi.new("uint32_t[1]")
    if hwnd == nil or C.as_sc_window_process(hwnd, pid) == 0 or pid[0] ~= C.as_sc_current_process() then
        return false, "not_front"
    end
    local client = ffi.new("as_screen_copy_rect")
    local origin = ffi.new("as_screen_copy_point")
    if C.as_sc_client_rect(hwnd, client) == 0 or C.as_sc_client_to_screen(hwnd, origin) == 0 then
        return false, "failed"
    end
    local client_w, client_h = client.right - client.left, client.bottom - client.top
    local sx, sy = client_w / space_w, client_h / space_h
    local left = math.max(0, math.floor(x * sx))
    local top = math.max(0, math.floor(y * sy))
    local width = math.min(client_w, math.ceil((x + w) * sx)) - left
    local height = math.min(client_h, math.ceil((y + h) * sy)) - top
    if width <= 0 or height <= 0 then
        return false, "failed"
    end

    local screen = C.as_sc_get_dc(nil)
    if screen == nil then
        return false, "failed"
    end
    local memory = C.as_sc_create_dc(screen)
    local bitmap = memory ~= nil and C.as_sc_create_bitmap(screen, width, height) or nil
    local result = false
    local reason = "failed" ---@type string?
    if bitmap ~= nil then
        local old = C.as_sc_select(memory, bitmap)
        local copied = C.as_sc_bitblt(memory, 0, 0, width, height, screen, origin.x + left, origin.y + top,
            SRCCOPY) ~= 0
        local black = copied and _black(C, memory, width, height)
        C.as_sc_select(memory, old)
        if black then
            reason = "black"
        elseif copied and _put(C, hwnd, bitmap) then
            result, reason = true, nil
        end
        if not result then
            C.as_sc_delete_object(bitmap)
        end
    end
    if memory ~= nil then
        C.as_sc_delete_dc(memory)
    end
    C.as_sc_release_dc(nil, screen)
    return result, reason
end

return ScreenCopy
