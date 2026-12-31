-- Shared defaults; treat theme values as immutable.
local theme = {
    font_size = 18,
    font_type = "proxima_nova_bold",
    font_color = Color.terminal_text_body(200, true),
    circumstance_color = {200,238,186,74},
    terminal_green_color = Color.terminal_text_body(200, true),
    gold_color = {200,238,186,74},
    disabled_color = {200,150,150,150},
    delete_color = {255,255,75,75},
    delete_color_background = {150,200,50,20},
    gold_highlight_color = {255,238,186,74},
    padding = 10,
}
local padding = theme.padding

local function default_sizes()
    local sizes = {}
    sizes.screen = {1920,1080}
    local main_view_size = {1820,980}
    local padding_half = padding / 2
    sizes.padding = padding
    sizes.padding_half = padding_half
    sizes.main_view = main_view_size
    sizes.header_1 = {main_view_size[1], main_view_size[2]*0.1}
    sizes.header_2 = {main_view_size[1], main_view_size[2]*0.075}
    sizes.header_tab = {main_view_size[1]*0.10, sizes.header_2[2]-padding}
    sizes.main_footer = {main_view_size[1], main_view_size[2]*0.025}
    local workspace_outer_size = {main_view_size[1], main_view_size[2]*0.8}
    local workspace_middle_size = {workspace_outer_size[1] - padding, workspace_outer_size[2] - padding}
    local workspace_inner_size = {workspace_outer_size[1] - (2*padding), workspace_outer_size[2] - (2*padding)}
    sizes.workspace_outer = workspace_outer_size
    sizes.workspace_middle = workspace_middle_size
    sizes.workspace_inner = workspace_inner_size
    sizes.anchor = {50,50+sizes.header_1[2]}
    sizes.workspace_anchor = {sizes.anchor[1], sizes.anchor[2] + sizes.header_2[2]}
    
    sizes.header_1_height = workspace_inner_size[2] * 0.1
    sizes.header_2_height = workspace_inner_size[2] * 0.075
    sizes.header_3_height = workspace_inner_size[2] * 0.05
    sizes.divider_height = 2
    sizes.scrollbar_width = 10

    sizes.report_anchor = {50 + (workspace_outer_size[1]/5) - padding_half,50 + sizes.header_1[2] + sizes.header_2[2]}
    local report_outer_size = {workspace_outer_size[1]*0.8, workspace_outer_size[2]}
    local report_inner_size = {report_outer_size[1]-(2*padding), report_outer_size[2]-(2*padding)}
    sizes.report_outer = report_outer_size
    sizes.report_inner = report_inner_size

    sizes.report_item_size = {sizes.workspace_inner[1]/5 - (2*padding) - sizes.scrollbar_width,sizes.header_3_height}

    sizes.loading_icon = {sizes.report_inner[1]*0.25, sizes.report_inner[1]*0.25}

    local rc_factor = 2/7
    local rc_factor_inv = 1 - rc_factor

    sizes.pt_headers = {report_inner_size[1], sizes.header_2_height + padding}
    sizes.pt_title_outer = {sizes.pt_headers[1]*rc_factor, sizes.pt_headers[2]}
    sizes.pt_title_inner = {sizes.pt_title_outer[1]-padding, sizes.pt_title_outer[2]-padding}
    sizes.pt_title_item = {sizes.pt_title_inner[1]-padding, sizes.pt_title_inner[2]-padding}
    sizes.pt_columns_outer = {sizes.pt_headers[1]*rc_factor_inv, sizes.pt_headers[2]}
    sizes.pt_columns_inner = {sizes.pt_columns_outer[1]-padding,sizes.header_2_height}
    sizes.pt_columns_item = {(sizes.pt_columns_inner[1]-padding_half)*0.25 - padding_half,sizes.pt_columns_inner[2]-padding}
    sizes.pt_columns_item_player_icon = {sizes.pt_columns_item[2], sizes.pt_columns_item[2]}
    sizes.pt_columns_item_player_name = {sizes.pt_columns_item[1] - sizes.pt_columns_item[2], sizes.pt_columns_item[2]}
    sizes.pt_rows_outer = {report_inner_size[1]*rc_factor, report_inner_size[2] - sizes.pt_columns_outer[2]}
    sizes.pt_rows_inner = {sizes.pt_rows_outer[1]-padding, sizes.pt_rows_outer[2]-padding}
    sizes.pt_rows_item = {sizes.pt_rows_inner[1]-padding, sizes.header_3_height}
    sizes.pt_values_outer = {report_inner_size[1]*rc_factor_inv, report_inner_size[2] - sizes.pt_columns_outer[2]}
    sizes.pt_values_inner = {sizes.pt_values_outer[1]-padding, sizes.pt_values_outer[2]-padding}
    sizes.pt_values_item = {sizes.pt_columns_item[1],sizes.header_3_height}
    return sizes
end

local function block_size(area_size, columns, rows, padding_level, subtract_width, subtract_height)
    subtract_width = subtract_width or 0
    subtract_height = subtract_height or 0 
    padding_level = padding_level or 0
    local workspace_x = area_size[1] - subtract_width
    local workspace_y = area_size[2] - subtract_height

    local x_dimension = workspace_x / columns
    local y_dimension = workspace_y / rows

    if padding_level > 0 then
        x_dimension = x_dimension - (padding_level * padding)
        y_dimension = y_dimension - (padding_level * padding)
    end
    
    return {x_dimension,y_dimension}
end

local function main_window(sizes)
    return {
        screen = {
            scale = "aspect_ratio",
            size = sizes.screen,
            vertical_alignment = "center",
            horizontal_alignment = "center",
        },
        main_window = {
            parent = "screen",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.main_view,
            position = {0,0,0},
        },
        scroll_test_pivot = {
            parent = "main_window",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {0,0},
            position = {0,0,0},
        },
        scroll_test_item = {
            parent = "scroll_test_pivot",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {100,100},
            position = {0,0,0},
        },
        scroll_test_scrollbar = {
            parent = "main_window",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {500,10},
            position = {0,0,0},
        },
        header_1 = {
            parent = "main_window",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.header_1,
            position = {0,0,0},
        },
        header_2 = {
            parent = "header_1",
            vertical_alignment = "bottom",
            horizontal_alignment = "left",
            size = sizes.header_2,
            position = {0,sizes.header_2[2],0},
        },
        exit_outer = {
            parent = "header_2",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {sizes.header_2[2],sizes.header_2[2]},
            position = {0,0,0},
        },
        exit_inner = {
            parent = "exit_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {sizes.header_2[2]-sizes.padding,sizes.header_2[2]-sizes.padding},
            position = {0,0,0},
        },
        main_workspace_outer = {
            parent = "header_2",
            vertical_alignment = "bottom",
            horizontal_alignment = "left",
            size = sizes.workspace_outer,
            position = {0,sizes.workspace_outer[2],0}
        },
        main_workspace_middle = {
            parent = "main_workspace_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.workspace_middle,
            position = {0,0,0}
        },
        main_workspace_inner = {
            parent = "main_workspace_middle",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.workspace_inner,
            position = {0,0,0}
        },
        main_footer = {
            parent = "main_window",
            vertical_alignment = "bottom",
            horizontal_alignment = "left",
            size = sizes.main_footer,
            position = {0,0,0},
        },
    }
end

 local function sessions(sizes)
    local session_item_size = block_size(sizes.workspace_inner, 6,2,1,sizes.scrollbar_width, sizes.header_2_height)
    local session_info_top = session_item_size[1] * (344/483) + 5

    return {
        screen = {
            scale = "aspect_ratio",
            size = sizes.screen,
            vertical_alignment = "center",
            horizontal_alignment = "center",
        },
        header_anchor = {
            parent = "screen",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = sizes.anchor,
        },
        header = {
            parent = "header_anchor",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.header_2,
            position = {0,0,0}
        },
        reports_tab = {
            parent = "header",
            vertical_alignment = "bottom",
            horizontal_alignment = "left",
            size = {sizes.header_tab[1] - sizes.padding,sizes.header_tab[2]-sizes.padding},
            position = {sizes.padding_half + sizes.padding,sizes.padding_half,0}
        },
        sessions_tab = {
            parent = "header",
            vertical_alignment = "bottom",
            horizontal_alignment = "left",
            size = sizes.header_tab,
            position = {sizes.header_tab[1] + sizes.padding_half,sizes.padding_half,0}
        },
        workspace_outer = {
            parent = "header",
            vertical_alignment = "bottom",
            horizontal_alignment = "left",
            size = sizes.workspace_outer,
            position = {0,sizes.workspace_outer[2],0}
        },
        sessions_toolbar = {
            parent = "workspace_outer",
            vertical_alignment = "top",
            horizontal_alignment = "center",
            -- Match the grid inset plus the half-padding around each card.
            size = {sizes.workspace_inner[1], sizes.header_2_height - sizes.padding},
            position = {sizes.padding_half, sizes.padding + sizes.padding_half, 0},
        },
         workspace_inner = {
             parent = "workspace_outer",
             vertical_alignment = "bottom",
             horizontal_alignment = "center",
             size = {sizes.workspace_inner[1], sizes.workspace_inner[2] - sizes.header_2_height},
             position = {0,-sizes.padding,0}
         },
         sessions_scrollbar = {
             parent = "workspace_inner",
             vertical_alignment = "center",
             horizontal_alignment = "right",
             size = {sizes.scrollbar_width,sizes.workspace_inner[2] - sizes.header_2_height - sizes.padding},
            position = {0,0,0}
        },
        sessions_pivot = {
            parent = "workspace_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = {0,0,0}
        },
         sessions_item_outer = {
             parent = "sessions_pivot",
             vertical_alignment = "top",
             horizontal_alignment = "left",
             size = block_size(sizes.workspace_inner, 6,2,0,sizes.scrollbar_width, sizes.header_2_height),
             position = {0,0,0}
         },
        sessions_item_inner = {
            parent = "sessions_item_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = session_item_size,
            position = {0,0,0}
        },
        sessions_item_location = {
            parent = "sessions_item_inner",
            vertical_alignment = "top",
            horizontal_alignment = "center",
            size = {session_item_size[1],session_item_size[1]*(269/483)},
            position = {0,0,0}
        },
        sessions_item_header = {
            parent = "sessions_item_inner",
            vertical_alignment = "top",
            horizontal_alignment = "center",
            size = {session_item_size[1],session_item_size[1]*(75/483)},
            position = {0,0,0}
        },
        sessions_item_circumstance = {
            parent = "sessions_item_location",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {session_item_size[1],session_item_size[1]*(75/483)},
            position = {0,0,0}
        },
        sessions_item_circumstance_left_bar = {
            parent = "sessions_item_circumstance",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {sizes.padding_half,session_item_size[1]*(75/483)},
            position = {0,0,0}
        },
        sessions_item_circumstance_icon = {
            parent = "sessions_item_circumstance",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {session_item_size[1]*(75/483),session_item_size[1]*(75/483)},
            position = {5,0,0}
        },
        sessions_item_circumstance_title = {
            parent = "sessions_item_circumstance",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {session_item_size[1] - (session_item_size[1]*(75/483)) - 10,session_item_size[1]*(75/483)},
            position = {session_item_size[1]*(75/483)+10,0,0}
        },
        sessions_item_difficulty = {
            parent = "sessions_item_location",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {100,session_item_size[1]*(75/483)},
            position = {0,session_item_size[1]*(75/483),0}
        },
        sessions_item_difficulty_icon = {
            parent = "sessions_item_difficulty",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {session_item_size[1]*(75/483),session_item_size[1]*(75/483)},
            position = {-1*session_item_size[1]*(75/483),5,0}
        },
        sessions_item_difficulty_bar = {
            parent = "sessions_item_difficulty",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {15,session_item_size[1]*(75/483)},
            position = {0,5,0}
        },
        sessions_item_info = {
            parent = "sessions_item_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {session_item_size[1]-20, session_item_size[2]-session_info_top-20},
            position = {10,session_info_top,0}
        },
    }
end

local function reports(sizes)
    local report_item_size = sizes.report_item_size

    return {
        screen = {
            scale = "aspect_ratio",
            size = sizes.screen,
            vertical_alignment = "center",
            horizontal_alignment = "center",
        },
        report_anchor = {
            parent = "screen",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = sizes.report_anchor,
        },
        report_space_outer = {
            parent = "report_anchor",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.report_outer,
            position = {0,0},
        },
        report_space_inner= {
            parent = "report_space_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.report_inner,
            position = {0,0},
        },
        error_message= {
            parent = "report_space_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {sizes.report_inner[1] - sizes.padding,0.5*sizes.report_inner[2]},
            position = {sizes.padding,0},
        },
        report_title_outer = {
            parent = "report_space_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.pt_title_outer,
            position = {0,0},
        },
        report_title_inner = {
            parent = "report_title_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.pt_title_inner,
            position = {0,0},
        },
        edit_button_outer = {
            parent = "report_title_inner",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {sizes.pt_title_item[2],sizes.pt_title_item[2]},
            position = {sizes.padding_half,0},
        },
        edit_button_inner = {
            parent = "edit_button_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {sizes.pt_title_item[2]-sizes.padding_half,sizes.pt_title_item[2] - sizes.padding_half},
            position = {0,0},
        },
        report_title_item = {
            parent = "report_title_inner",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {sizes.pt_title_item[1]-sizes.pt_title_item[2],sizes.pt_title_item[2]},
            position = {-1*sizes.padding_half,0},
        },
        header_anchor = {
            parent = "screen",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = sizes.anchor,
        },
        header = {
            parent = "header_anchor",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.header_2,
            position = {0,0,0}
        },
        reports_tab = {
            parent = "header",
            vertical_alignment = "bottom",
            horizontal_alignment = "left",
            size = sizes.header_tab,
            position = {sizes.padding_half,sizes.padding_half,0}
        },
        sessions_tab = {
            parent = "header",
            vertical_alignment = "bottom",
            horizontal_alignment = "left",
            size = {sizes.header_tab[1],sizes.header_tab[2]-sizes.padding},
            position = {sizes.header_tab[1] + sizes.padding_half,sizes.padding_half,0}
        },
        workspace_outer = {
            parent = "header",
            vertical_alignment = "bottom",
            horizontal_alignment = "left",
            size = sizes.workspace_outer,
            position = {0,sizes.workspace_outer[2],0}
        },
        workspace_inner = {
            parent = "workspace_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.workspace_inner,
            position = {0,0,0}
        },
        loading_icon = {
            parent = "workspace_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.loading_icon,
            position = {0,0},
        },
        block_1_outer = {
            parent = "workspace_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = block_size(sizes.workspace_inner, 5,2),
            position = {0,0,0}
        },
        block_1_inner = {
            parent = "block_1_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = block_size(sizes.workspace_inner, 5,2,1),
            position = {0,0,0}
        },
        reports_outer = {
            parent = "block_1_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {block_size(sizes.workspace_inner, 5,2,1)[1], block_size(sizes.workspace_inner, 5,2,1)[2] - sizes.header_3_height - sizes.padding_half},
            position = {0,0,0}
        },
        reports_inner = {
            parent = "reports_outer",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {block_size(sizes.workspace_inner, 5,2,2)[1], block_size(sizes.workspace_inner, 5,2,2)[2] - sizes.header_2_height},
            position = {sizes.padding_half,sizes.padding_half,0}
        },
        reports_scrollbar = {
            parent = "reports_outer",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {sizes.scrollbar_width,block_size(sizes.workspace_inner, 5,2,2)[2] - sizes.header_3_height - sizes.padding_half},
            position = {-0.5*sizes.padding_half,0,0}
        },
        reports_pivot = {
            parent = "reports_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = {0,0,0}
        },
        reports_item = {
            parent = "reports_pivot",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = report_item_size,
            position = {0,0,0}
        },
        reports_item_left_bar = {
            parent = "reports_item",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {sizes.padding_half, report_item_size[2]},
            position = {0,0,0}
        },
        create_report_outer = {
            parent = "block_1_outer",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,0)[1], sizes.header_3_height},
            position = {0,0,0}
        },
        create_report_inner = {
            parent = "create_report_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,1)[1], sizes.header_3_height},
            position = {0,0,0}
        },
        block_2_outer = {
            parent = "workspace_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = block_size(sizes.workspace_inner, 5,2),
            position = {0,block_size(sizes.workspace_inner, 5,2)[2],0}
        },
        block_2_inner = {
            parent = "block_2_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = block_size(sizes.workspace_inner, 5,2,1),
            position = {0,0,0}
        },
        report_rows_header_outer = {
            parent = "block_2_inner",
            vertical_alignment = "top",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,0)[1], sizes.header_3_height + sizes.padding},
            position = {0,0,0}
        },
        report_rows_header_inner = {
            parent = "report_rows_header_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,1)[1], sizes.header_3_height},
            position = {0,0,0}
        },
        report_rows_outer = {
            parent = "report_rows_header_outer",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,1)[1], block_size(sizes.workspace_inner, 5,2,1)[2] - 2*(sizes.header_3_height + sizes.padding)},
            position = {0,block_size(sizes.workspace_inner, 5,2,1)[2] - 2*(sizes.header_3_height + sizes.padding),0}
        },
        report_rows_inner = {
            parent = "report_rows_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,2)[1], block_size(sizes.workspace_inner, 5,2,2)[2] - 2*(sizes.header_3_height + sizes.padding)},
            position = {0,0,0}
        },
        sessions_select_outer = {
            parent = "block_2_outer",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,0)[1], sizes.header_3_height + sizes.padding},
            position = {0,0,0}
        },
        sessions_select_inner = {
            parent = "sessions_select_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,1)[1], sizes.header_3_height},
            position = {0,0,0}
        },
        session_id = {
            parent = "sessions_select_outer",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,1)[1],sizes.main_footer[2]},
            position = {0,sizes.main_footer[2]+sizes.padding_half,0}
        },
    }
end

local function report_rows_order(sizes)
    local report_item_size = sizes.report_item_size

    return {
        screen = {
            scale = "aspect_ratio",
            size = sizes.screen,
            vertical_alignment = "center",
            horizontal_alignment = "center",
        },
        header_anchor = {
            parent = "screen",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = {sizes.anchor[1]+sizes.padding,sizes.anchor[2]+block_size(sizes.workspace_inner, 5,2)[2]+sizes.header_2[2]+sizes.padding_half}
        },
        block_1_outer = {
            parent = "header_anchor",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = block_size(sizes.workspace_inner, 5,2),
            position = {0,0,0}
        },
        block_1_inner = {
            parent = "block_1_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = block_size(sizes.workspace_inner, 5,2,1),
            position = {0,0,0}
        },
        report_rows_header_outer = {
            parent = "block_1_inner",
            vertical_alignment = "top",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,0)[1], sizes.header_3_height + sizes.padding},
            position = {0,0,0}
        },
        report_rows_header_inner = {
            parent = "report_rows_header_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,1)[1], sizes.header_3_height},
            position = {0,0,0}
        },
        report_rows_outer = {
            parent = "report_rows_header_outer",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,1)[1], block_size(sizes.workspace_inner, 5,2,1)[2] - (sizes.header_3_height + sizes.padding_half)},
            position = {0,block_size(sizes.workspace_inner, 5,2,1)[2] - (sizes.header_3_height + sizes.padding_half),0}
        },
        report_rows_inner = {
            parent = "report_rows_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {block_size(sizes.workspace_inner, 5,2,2)[1], block_size(sizes.workspace_inner, 5,2,2)[2] - (sizes.header_3_height + sizes.padding_half)},
            position = {0,0,0}
        },
        report_rows_scrollbar = {
            parent = "report_rows_inner",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {sizes.scrollbar_width,block_size(sizes.workspace_inner, 5,2,2)[2] - sizes.header_3_height - sizes.padding_half},
            position = {1,0,0}
        },
        report_rows_pivot = {
            parent = "report_rows_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = {0,0,0}
        },
        report_rows_item = {
            parent = "report_rows_pivot",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = report_item_size,
            position = {0,0,0}
        },
        report_rows_item_left_bar = {
            parent = "report_rows_item",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {sizes.padding_half, report_item_size[2]},
            position = {0,0,0}
        },
        report_rows_item_up_arrow = {
            parent = "report_rows_item",
            vertical_alignment = "top",
            horizontal_alignment = "right",
            size = {report_item_size[2]*0.5-sizes.padding_half, report_item_size[2]*0.5-sizes.padding_half},
            position = {-1*sizes.padding,sizes.padding_half,0}
        },
        report_rows_item_down_arrow = {
            parent = "report_rows_item",
            vertical_alignment = "bottom",
            horizontal_alignment = "right",
            size = {report_item_size[2]*0.5-sizes.padding_half, report_item_size[2]*0.5-sizes.padding_half},
            position = {-1*sizes.padding,-1*sizes.padding_half,0}
        },
    }
end

local function pivot_table(sizes)
    return {
        screen = {
            scale = "aspect_ratio",
            size = sizes.screen,
            vertical_alignment = "center",
            horizontal_alignment = "center",
        },
        anchor = {
            parent = "screen",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = sizes.report_anchor
        },
        report_outer = {
            parent = "anchor",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.report_outer,
            position = {0,0},
        },
        report_inner = {
            parent = "report_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.report_inner,
            position = {0,0},
        },
        headers = {
            parent = "report_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.pt_headers,
            position = {0,0},
        },
        columns_outer = {
            parent = "headers",
            vertical_alignment = "top",
            horizontal_alignment = "right",
            size = sizes.pt_columns_outer,
            position = {0,0},
        },
        columns_inner = {
            parent = "columns_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.pt_columns_inner,
            position = {0,0},
        },
        columns_grid = {
            parent = "columns_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {sizes.pt_columns_inner[1] - sizes.scrollbar_width - 2*sizes.padding, sizes.pt_columns_inner[2]},
            position = {0,0},
        },
        columns_pivot = {
            parent = "columns_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = {0,0},
        },
        columns_item = {
            parent = "columns_pivot",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.pt_columns_item,
            position = {sizes.padding_half,sizes.padding_half},
        },
        columns_item_player_icon = {
            parent = "columns_item",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.pt_columns_item_player_icon,
            position = {0,0},
        },
        columns_item_player_name = {
            parent = "columns_item",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.pt_columns_item_player_name,
            position = {0,0},
        },
        rows_outer = {
            parent = "report_inner",
            vertical_alignment = "bottom",
            horizontal_alignment = "left",
            size = sizes.pt_rows_outer,
            position = {0,0},
        },
        rows_inner = {
            parent = "rows_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.pt_rows_inner,
            position = {0,0},
        },
        rows_grid = {
            parent = "rows_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {sizes.pt_rows_inner[1], sizes.pt_rows_inner[2] - sizes.scrollbar_width - 2*sizes.padding},
            position = {0,0},
        },
        rows_pivot = {
            parent = "rows_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = {sizes.padding_half,0},
        },
        rows_item = {
            parent = "rows_pivot",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.pt_rows_item,
            position = {0,0},
        },
        rows_item_collapsed = {
            parent = "rows_pivot",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {sizes.pt_rows_item[1],0},
            position = {0,0},
        },
        values_outer = {
            parent = "report_inner",
            vertical_alignment = "bottom",
            horizontal_alignment = "right",
            size = sizes.pt_values_outer,
            position = {0,0},
        },
        values_inner = {
            parent = "values_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.pt_values_inner,
            position = {0,0},
        },
        values_grid = {
            parent = "values_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {sizes.pt_values_inner[1] - sizes.scrollbar_width - 2*sizes.padding, sizes.pt_values_inner[2]- sizes.scrollbar_width - 2*sizes.padding},
            position = {0,0},
        },
        rows_values_vertical_scrollbar = {
            parent = "values_inner",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {sizes.scrollbar_width, sizes.pt_values_inner[2] - 4*sizes.padding},
            position = {-5,0},
        },
        columns_values_horizontal_scrollbar = {
            parent = "values_inner",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {sizes.pt_values_inner[1] - 4*sizes.padding,sizes.scrollbar_width},
            position = {0,-5},
        },
        values_pivot = {
            parent = "values_inner",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = {0,0},
        },
        values_item = {
            parent = "values_pivot",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.pt_values_item,
            position = {0,0},
        },
    }
end

local function edit_report_settings(sizes)
    local editor_block_size = block_size(sizes.workspace_inner, 4, 1, 1)
    local report_settings_row_size = {editor_block_size[1]-sizes.padding, sizes.header_3_height+padding - 1}

    return {
        screen = {
            scale = "aspect_ratio",
            size = sizes.screen,
            vertical_alignment = "center",
            horizontal_alignment = "center",
        },
        header_anchor = {
            parent = "screen",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = sizes.anchor,
        },
        header = {
            parent = "header_anchor",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.header_2,
            position = {0,0,0}
        },
        edit_tab = {
            parent = "header",
            vertical_alignment = "bottom",
            horizontal_alignment = "left",
            size = sizes.header_tab,
            position = {sizes.padding_half,sizes.padding_half,0}
        },
        workspace_anchor = {
            parent = "screen",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = sizes.workspace_anchor,
        },
        workspace_outer = {
            parent = "workspace_anchor",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.workspace_outer,
            position = {0,0},
        },
        workspace_middle = {
            parent = "workspace_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.workspace_middle,
            position = {0,0},
        },
        workspace_inner = {
            parent = "workspace_middle",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.workspace_inner,
            position = {0,0},
        },
        block_1_outer = {
            parent = "workspace_inner",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = editor_block_size,
            position = {sizes.padding_half,0},
        },
        report_settings_header_outer = {
            parent = "block_1_outer",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1],sizes.header_2_height},
            position = {0,0},
        },
        report_settings_header_inner = {
            parent = "report_settings_header_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {editor_block_size[1] - sizes.padding,sizes.header_2_height - sizes.padding},
            position = {0,0},
        },
        report_settings_frame = {
            parent = "block_1_outer",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1],editor_block_size[2] - sizes.header_2_height - 3*(sizes.header_3_height+sizes.padding_half)},
            position = {0,sizes.header_2_height},
        },
        name_row = {
            parent = "report_settings_frame",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = report_settings_row_size,
            position = {sizes.padding_half,0},
        },
        name_title = {
            parent = "name_row",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {0.25*report_settings_row_size[1],report_settings_row_size[2]},
            position = {sizes.padding_half,0},
        },
        name_input = {
            parent = "name_row",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {0.75*report_settings_row_size[1],report_settings_row_size[2]-sizes.padding},
            position = {0,0},
        },
        template_row = {
            parent = "report_settings_frame",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = report_settings_row_size,
            position = {sizes.padding_half,report_settings_row_size[2]+sizes.padding_half},
        },
        template_title = {
            parent = "template_row",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {0.25*report_settings_row_size[1],report_settings_row_size[2]},
            position = {sizes.padding_half,0},
        },
        template_input = {
            parent = "template_row",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {0.75*report_settings_row_size[1],report_settings_row_size[2]-sizes.padding},
            position = {0,0},
        },
        dataset_row = {
            parent = "report_settings_frame",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = report_settings_row_size,
            position = {sizes.padding_half,2*(report_settings_row_size[2]+sizes.padding_half)},
        },
        dataset_title = {
            parent = "dataset_row",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {0.25*report_settings_row_size[1],report_settings_row_size[2]},
            position = {sizes.padding_half,0},
        },
        dataset_input = {
            parent = "dataset_row",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {0.75*report_settings_row_size[1],report_settings_row_size[2]-sizes.padding},
            position = {0,0},
        },
        report_type_row = {
            parent = "report_settings_frame",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = report_settings_row_size,
            position = {sizes.padding_half,3*(report_settings_row_size[2]+sizes.padding_half)},
        },
        report_type_title = {
            parent = "report_type_row",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {0.25*report_settings_row_size[1],report_settings_row_size[2]},
            position = {sizes.padding_half,0},
        },
        report_type_input = {
            parent = "report_type_row",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {0.75*report_settings_row_size[1],report_settings_row_size[2]-sizes.padding},
            position = {0,0},
        },
        delete_row = {
            parent = "report_settings_frame",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {editor_block_size[1],sizes.header_3_height},
            position = {0,sizes.header_3_height+sizes.padding_half},
        },
        exit_row = {
            parent = "report_settings_frame",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {editor_block_size[1],sizes.header_3_height},
            position = {0,2*(sizes.header_3_height+sizes.padding_half)},
        },
        save_row = {
            parent = "report_settings_frame",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {editor_block_size[1],sizes.header_3_height},
            position = {0,3*(sizes.header_3_height+sizes.padding_half)},
        },
    }
end

local function edit_pivot_table(sizes)
    local editor_block_size = block_size(sizes.workspace_inner, 4, 1, 1)
    local report_settings_row_size = {editor_block_size[1]-sizes.padding, sizes.header_3_height+padding - 1}
    local column_block_size = {editor_block_size[1], sizes.header_2_height + sizes.header_3_height + sizes.padding}
    local rows_block_size = {editor_block_size[1], (editor_block_size[2]-column_block_size[2]-sizes.header_3_height-sizes.padding)/2 - sizes.header_3_height - sizes.padding}
    local values_block_size = {rows_block_size[1], rows_block_size[2] + 2*sizes.header_3_height + 2*sizes.padding}

    return {
        screen = {
            scale = "aspect_ratio",
            size = sizes.screen,
            vertical_alignment = "center",
            horizontal_alignment = "center",
        },
        header_anchor = {
            parent = "screen",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = sizes.anchor,
        },
        header = {
            parent = "header_anchor",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.header_2,
            position = {0,0,0}
        },
        workspace_anchor = {
            parent = "screen",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = sizes.workspace_anchor,
        },
        workspace_outer = {
            parent = "workspace_anchor",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = sizes.workspace_outer,
            position = {0,0},
        },
        workspace_middle = {
            parent = "workspace_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.workspace_middle,
            position = {0,0},
        },
        workspace_inner = {
            parent = "workspace_middle",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = sizes.workspace_inner,
            position = {0,0},
        },
        block_1_outer = {
            parent = "workspace_inner",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = editor_block_size,
            position = {sizes.padding_half,0},
        },
        expand_row = {
            parent = "pivot_table_settings_frame",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = report_settings_row_size,
            position = {sizes.padding_half,0},
        },
        expand_title = {
            parent = "expand_row",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {0.25*report_settings_row_size[1],report_settings_row_size[2]},
            position = {sizes.padding_half,0},
        },
        expand_input = {
            parent = "expand_row",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {0.75*report_settings_row_size[1],report_settings_row_size[2]-sizes.padding},
            position = {0,0},
        },
        dataset_fields_header_outer = {
            parent = "block_1_outer",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1],sizes.header_2_height},
            position = {editor_block_size[1] + sizes.padding,0},
        },
        dataset_fields_header_inner = {
            parent = "dataset_fields_header_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {editor_block_size[1] - sizes.padding, sizes.header_2_height - sizes.padding},
            position = {0,0},
        },
        dataset_fields_frame = {
            parent = "block_1_outer",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1], editor_block_size[2] - sizes.header_2_height},
            position = {editor_block_size[1] + sizes.padding,sizes.header_2_height},
        },
        dataset_fields_grid = {
            parent = "dataset_fields_frame",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {editor_block_size[1] - sizes.padding, editor_block_size[2] - sizes.header_2_height - sizes.padding},
            position = {0,0},
        },
        dataset_fields_scrollbar = {
            parent = "dataset_fields_grid",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {sizes.scrollbar_width, editor_block_size[2] - sizes.header_2_height - sizes.padding},
            position = {0,0},
        },
        dataset_fields_pivot = {
            parent = "dataset_fields_grid",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = {0,0},
        },
        dataset_fields_item = {
            parent = "dataset_fields_pivot",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1] - sizes.padding - sizes.scrollbar_width,sizes.header_3_height},
            position = {0,0},
        },
        edit_item = {
            parent = "dataset_fields_grid",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1] - sizes.padding - sizes.scrollbar_width,sizes.header_3_height},
            position = {0,0},
        },
        column_block = {
            parent = "block_1_outer",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = column_block_size,
            position = {2*(editor_block_size[1]+sizes.padding),0},
        },
        column_header_outer = {
            parent = "column_block",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1],sizes.header_2_height},
            position = {0,0},
        },
        column_header_inner = {
            parent = "column_header_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {editor_block_size[1] - sizes.padding, sizes.header_2_height - sizes.padding},
            position = {0,0},
        },
        column_frame = {
            parent = "column_block",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1], sizes.header_3_height + sizes.padding},
            position = {0,sizes.header_2_height},
        },
        column_grid = {
            parent = "column_frame",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {editor_block_size[1]-sizes.padding, sizes.header_3_height},
            position = {0,0},
        },
        column_pivot = {
            parent = "column_grid",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = {0,0},
        },
        column_item = {
            parent = "column_pivot",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1] - sizes.padding,sizes.header_3_height},
            position = {0,0},
        },
        rows_block = {
            parent = "block_1_outer",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = rows_block_size,
            position = {2*(editor_block_size[1]+sizes.padding),column_block_size[2]},
        },
        rows_header_outer = {
            parent = "rows_block",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1],sizes.header_2_height},
            position = {0,0},
        },
        rows_header_inner = {
            parent = "rows_header_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {editor_block_size[1] - sizes.padding, sizes.header_2_height - sizes.padding},
            position = {0,0},
        },
        rows_frame = {
            parent = "rows_block",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1], rows_block_size[2] - sizes.header_2_height},
            position = {0,sizes.header_2_height},
        },
        rows_grid = {
            parent = "rows_frame",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {editor_block_size[1] - sizes.padding, rows_block_size[2] - sizes.header_2_height - sizes.padding},
            position = {0,0},
        },
        rows_scrollbar = {
            parent = "rows_grid",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {sizes.scrollbar_width, rows_block_size[2] - sizes.header_2_height - sizes.padding},
            position = {0,0},
        },
        rows_pivot = {
            parent = "rows_grid",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = {0,0},
        },
        rows_item = {
            parent = "rows_pivot",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1] - sizes.padding - sizes.scrollbar_width,sizes.header_3_height},
            position = {0,0},
        },
        values_block = {
            parent = "block_1_outer",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = rows_block_size,
            position = {2*(editor_block_size[1]+sizes.padding),column_block_size[2]+rows_block_size[2]},
        },
        values_header_outer = {
            parent = "values_block",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1],sizes.header_2_height},
            position = {0,0},
        },
        values_header_inner = {
            parent = "values_header_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {editor_block_size[1] - sizes.padding, sizes.header_2_height - sizes.padding},
            position = {0,0},
        },
        values_frame = {
            parent = "values_block",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {values_block_size[1], values_block_size[2] - sizes.header_2_height},
            position = {0,sizes.header_2_height},
        },
        values_grid = {
            parent = "values_frame",
            vertical_alignment = "top",
            horizontal_alignment = "center",
            size = {values_block_size[1] - sizes.padding, values_block_size[2] - sizes.header_2_height - sizes.padding},
            position = {0,sizes.padding_half},
        },
        values_scrollbar = {
            parent = "values_grid",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {sizes.scrollbar_width, values_block_size[2] - sizes.header_2_height - 2*sizes.padding},
            position = {2.5,0},
        },
        values_pivot = {
            parent = "values_grid",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {0,0},
            position = {0,0},
        },
        values_item = {
            parent = "values_pivot",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1] - sizes.padding - sizes.scrollbar_width,sizes.header_3_height},
            position = {0,0},
        },
        values_item_expanded = {
            parent = "values_pivot",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1] - sizes.padding - sizes.scrollbar_width, 6*(sizes.header_3_height + sizes.padding_half)},
            position = {0,0},
        },
        values_item_settings = {
            parent = "values_item_expanded",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {editor_block_size[1] - sizes.padding - sizes.scrollbar_width, 5*(sizes.header_3_height + sizes.padding_half)},
            position = {0,0},
        },
        values_item_setting = {
            parent = "values_item_settings",
            vertical_alignment = "top",
            horizontal_alignment = "center",
            size = {editor_block_size[1] - sizes.padding - sizes.scrollbar_width,sizes.header_3_height},
            position = {0,sizes.padding_half},
        },
        values_item_setting_header = {
            parent = "values_item_setting",
            vertical_alignment = "center",
            horizontal_alignment = "left",
            size = {0.25*(editor_block_size[1] - sizes.padding - sizes.scrollbar_width),sizes.header_3_height},
            position = {0,0},
        },
        values_item_setting_input = {
            parent = "values_item_setting",
            vertical_alignment = "center",
            horizontal_alignment = "right",
            size = {0.75*(editor_block_size[1] - 1.5*sizes.padding - sizes.scrollbar_width),sizes.header_3_height},
            position = {-1*sizes.padding_half,0},
        },
        values_add_calculated_field = {
            parent = "values_frame",
            vertical_alignment = "bottom",
            horizontal_alignment = "center",
            size = {editor_block_size[1],sizes.header_3_height},
            position = {0,sizes.header_3_height+sizes.padding},
        },
        data_filter_block = {
            parent = "block_1_outer",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1], column_block_size[2]+rows_block_size[2]},
            position = {3*(editor_block_size[1]+sizes.padding),0},
        },
        data_filter_header_outer = {
            parent = "data_filter_block",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1],sizes.header_2_height},
            position = {0,0},
        },
        data_filter_header_inner = {
            parent = "data_filter_header_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {editor_block_size[1] - sizes.padding, sizes.header_2_height - sizes.padding},
            position = {0,0},
        },
        data_filter_frame = {
            parent = "data_filter_block",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1], (column_block_size[2]+rows_block_size[2]) - sizes.header_2_height},
            position = {0,sizes.header_2_height},
        },
        data_filter_input = {
            parent = "data_filter_frame",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {editor_block_size[1] - sizes.padding, (column_block_size[2]+rows_block_size[2]) - sizes.header_2_height - sizes.padding},
            position = {0,0},
        },
        pivot_table_settings_block = {
            parent = "block_1_outer",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1], column_block_size[2]+rows_block_size[2]},
            position = {3*(editor_block_size[1]+sizes.padding),column_block_size[2]+rows_block_size[2]},
        },
        pivot_table_settings_header_outer = {
            parent = "pivot_table_settings_block",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {editor_block_size[1],sizes.header_2_height},
            position = {0,0},
        },
        pivot_table_settings_header_inner = {
            parent = "pivot_table_settings_header_outer",
            vertical_alignment = "center",
            horizontal_alignment = "center",
            size = {editor_block_size[1] - sizes.padding, sizes.header_2_height - sizes.padding},
            position = {0,0},
        },
        pivot_table_settings_frame = {
            parent = "pivot_table_settings_block",
            vertical_alignment = "top",
            horizontal_alignment = "left",
            size = {values_block_size[1], values_block_size[2] - sizes.header_2_height + sizes.header_3_height + sizes.padding},
            position = {0, sizes.header_2_height},
        },
    }
end

local builders = {
    main_window = main_window,
    sessions = sessions,
    reports = reports,
    report_rows_order = report_rows_order,
    pivot_table = pivot_table,
    edit_report_settings = edit_report_settings,
    edit_pivot_table = edit_pivot_table,
}

local function definition(scene_name, sizes)
    local build = assert(builders[scene_name], "Unknown UI scene: " .. tostring(scene_name))
    return build(sizes)
end

return {
    theme = theme,
    default_sizes = default_sizes,
    block_size = block_size,
    definition = definition,
}
