{#- Lowercase the status and map every cancel spelling to 'cancelled' (D14). -#}
{% macro normalise_status(column) %}
    case
        when lower(trim({{ column }})) in ('canceled', 'cancelled') then 'cancelled'
        else lower(trim({{ column }}))
    end
{% endmacro %}
