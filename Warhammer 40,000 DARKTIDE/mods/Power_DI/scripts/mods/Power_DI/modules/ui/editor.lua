local function new(state, scene, settings_build, pivot_build, show_reports)
    local draft, pane
    local delete_timer = {}

    local function reset()
        draft, pane = nil, nil
    end

    local function close()
        reset()
        delete_timer.remaining = nil
    end

    local function tick(dt)
        if delete_timer.remaining then
            delete_timer.remaining = delete_timer.remaining - dt
        end
    end

    local function open(mode)
        draft = {mode = mode}
        settings_build(draft, delete_timer)
        if mode == "edit" and state.selected_report_id then
            local template = state.PDI.utilities.safe_clone(state.user_reports[state.selected_report_id])
            pane = pivot_build(draft)
            pane.create_dataset_field_widgets(template.dataset_name)
            pane.load_report_template_to_edit(template)
        end
    end

    local function settings_check(widgets_by_name)
        local template_input_widget = widgets_by_name.template_input
        local template_input_content = template_input_widget.content
        local template_input_selected_index = template_input_content.selected_index
        local dataset_input_widget = widgets_by_name.dataset_input
        local dataset_input_content = dataset_input_widget.content
        local dataset_input_selected_index = dataset_input_content.selected_index
        local report_type_input_widget = widgets_by_name.report_type_input
        local report_type_input_content = report_type_input_widget.content
        local report_type_input_selected_index = report_type_input_content.selected_index

        return template_input_selected_index and dataset_input_selected_index and report_type_input_selected_index and true
    end

    local function handle_new(draft, widgets_by_name)
        local setting_changed = draft.setting_changed

        if setting_changed then
            scene.destroy_scenegraph("edit_pivot_table")
            pane = nil
            draft.filter_baseline, draft.original_filter_text = nil, nil
        end

        if not draft.minimal_settings or setting_changed then
            if settings_check(widgets_by_name) then
                local dataset_input_widget = widgets_by_name.dataset_input
                local dataset_input_content = dataset_input_widget.content
                local dataset_input_selected_index = dataset_input_content.selected_index

                local template_input_widget = widgets_by_name.template_input
                local template_input_content = template_input_widget.content
                local template_input_selected_index = template_input_content.selected_index

                draft.minimal_settings = true
                draft.setting_changed = false
                pane = pivot_build(draft)
                local dataset_name = dataset_input_widget.content.options[dataset_input_selected_index].id
                pane.create_dataset_field_widgets(dataset_name)

                if template_input_selected_index == 1 then
                    return
                end
                local name_input_widget = widgets_by_name.name_input
                local name_input_content = name_input_widget.content
                local name_input_text = name_input_content.input_text
                local template_name = template_input_widget.content.options[template_input_selected_index].id
                local template = state.PDI.report_manager.get_report_template(template_name)
                local template_name = template.name
                template.name = name_input_text or ""
                template.template_name = template_name
                pane.load_report_template_to_edit(template)
            end
        end
    end

    local function save_logic(draft, widgets_by_name)
        if not settings_check(widgets_by_name) then
            draft.save_check = nil
            return
        end

        local report_name_input_widget = widgets_by_name.name_input
        local report_name = report_name_input_widget.content.input_text

        if not report_name or report_name == "" then
            draft.save_check = nil
            return
        end
        local edit_pivot_table_scenegraph_settings = state.scenegraphs_data.edit_pivot_table
        local edit_pivot_table_grids = edit_pivot_table_scenegraph_settings.grids

        local column_grid_settings = edit_pivot_table_grids.column
        local column_grid_widgets = column_grid_settings.widgets

        if #column_grid_widgets == 0 then
            draft.save_check = nil
            return
        end

        local rows_grid_settings = edit_pivot_table_grids.rows
        local rows_grid_widgets = rows_grid_settings.widgets

        if #rows_grid_widgets == 0 then
            draft.save_check = nil
            return
        end

        local values_grid_settings = edit_pivot_table_grids.values
        local values_grid_widgets = values_grid_settings.widgets

        if #values_grid_widgets == 0 then
            draft.save_check = nil
            return
        end

        for _, value_widget in ipairs(values_grid_widgets) do
            local value_template = value_widget.content.value_template
            local label = value_template.label
            if not label or label == "" then
                draft.save_check = nil
                return
            end
            local value_type = value_template.type
            if not value_type then
                draft.save_check = nil
                return
            end
            if value_type == "calculated_field" then
                local function_string = value_template.function_string
                if not function_string or function_string == "" then
                    draft.save_check = nil
                    return
                end
            else
                local field_name = value_template.field_name
                if not field_name or field_name == "" then
                    draft.save_check = nil
                    return
                end
            end
            local format = value_template.format
            if not format then
                draft.save_check = nil
                return
            end
            local visible = value_template.visible
            if not type(visible) then
                draft.save_check = nil
                return
            end
        end

        draft.save_check = true
    end

    local function get_empty_report_template()
        local empty_report_template = {
            columns = {},
            rows = {},
            values = {},
            filters = {},
        }
        return empty_report_template
    end

    local function generate_report_template(draft, widgets_by_name)
        local report_template = get_empty_report_template()

        local name_input_widget = widgets_by_name.name_input
        local name_input_content = name_input_widget.content
        local report_name = name_input_content.input_text

        local template_input_widget = widgets_by_name.template_input
        local template_input_content = template_input_widget.content
        local template_input_selected_index = template_input_content.selected_index
        local template_name = template_input_content.options[template_input_selected_index].id
        local dataset_input_widget = widgets_by_name.dataset_input
        local dataset_input_content = dataset_input_widget.content
        local dataset_input_selected_index = dataset_input_content.selected_index
        local dataset_name = dataset_input_content.options[dataset_input_selected_index].id
        local report_type_input_widget = widgets_by_name.report_type_input
        local report_type_input_content = report_type_input_widget.content
        local report_type_input_selected_index = report_type_input_content.selected_index
        local report_type_name = report_type_input_content.options[report_type_input_selected_index].id

        report_template.name = report_name
        report_template.template_name = template_name
        report_template.dataset_name = dataset_name
        report_template.report_type = report_type_name

        local scenegraph_settings = state.scenegraphs_data.edit_pivot_table
        local grids = scenegraph_settings.grids
        local column_widget = grids.column.widgets[1]

        report_template.columns[1] = column_widget.name

        local rows_widgets = grids.rows.widgets
        local rows = report_template.rows
        for _, rows_widget in ipairs(rows_widgets) do
            rows[#rows+1] = rows_widget.name
        end

        local values_widgets = grids.values.widgets
        local values = report_template.values

        for _, value_widget in ipairs(values_widgets) do
            local value_template = value_widget.content.value_template
            values[#values+1] = value_template
        end

        local data_filter_input_widget = scenegraph_settings.widgets_by_name.data_filter_input
        local data_filter_string = data_filter_input_widget.content.input_text
        local baseline = draft.filter_baseline
        -- The editor dropdown uses a localization key; preserve the saved report type.
        if baseline and baseline.report_type then report_template.report_type = baseline.report_type end
        if baseline and data_filter_string == draft.original_filter_text then
            report_template.filters = state.PDI.utilities.safe_clone(baseline.filters or {})
            report_template.filter_function_string = baseline.filter_function_string
        elseif data_filter_string and data_filter_string ~= "" then
            report_template.filters[1] = data_filter_string
        end

        return report_template
    end

    local function update()
        if not draft then
            return
        end

        if draft.exit then
            reset()
            show_reports()
            return
        end

        if draft.delete_report then
            state.PDI.report_manager.delete_user_report(state.selected_report_id)
            state.selected_report_id = nil
            reset()
            show_reports()
            return
        end

        local edit_report_settings_scenegraph_settings = state.scenegraphs_data.edit_report_settings
        local widgets_by_name = edit_report_settings_scenegraph_settings.widgets_by_name

        local save_requested = draft.save_report and not draft.setting_changed
        draft.save_report = nil
        if draft.mode == "new" then
            handle_new(draft, widgets_by_name)
        end
        save_logic(draft, widgets_by_name)

        if save_requested and draft.save_check then
            local report_template = generate_report_template(draft, widgets_by_name)

            if draft.mode == "edit" then
                report_template.id = state.selected_report_id
                report_template.stock_filter_migration = 1
                if report_template.template_name == "mloc_attack_report" then
                    report_template.stock_hp_loss_migration = 1
                end
                state.user_reports[state.selected_report_id] = report_template
                state.PDI.save_manager.save_user_data()
            else
                local report_id = state.PDI.report_manager.add_user_report(report_template)
                state.selected_report_id = report_id
            end

            reset()
            show_reports()
        end
    end

    return {
        open = open,
        update = update,
        reset = reset,
        close = close,
        tick = tick,
    }
end

return { new = new }
