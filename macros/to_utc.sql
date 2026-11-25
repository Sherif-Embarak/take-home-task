{#- Convert a text timestamp to UTC (D10).
    If the value has an offset (e.g. +01:00), use it as written.
    Otherwise read it as local time in the client's timezone from the seed.
    Unparseable or empty values, or a missing client timezone, give null (held back). -#}
{% macro to_utc(column, timezone_column) %}
    case
        when regexp_matches({{ column }}, '[+-]\d{2}:\d{2}$') then try_cast({{ column }} as timestamptz)
        else timezone({{ timezone_column }}, try_cast({{ column }} as timestamp))
    end
{% endmacro %}
