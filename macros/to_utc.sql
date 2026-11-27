{#- Convert a text timestamp to UTC (D10).
    Ends with a time and no offset: read as local time in the client's timezone from the seed.
    Ends with an offset (Z, +01:00, +0100 or +01): use it as written.
    Anything else, an unparseable value or a missing client timezone gives null (held back). -#}
{% macro to_utc(column, timezone_column) %}
    case
        when regexp_matches({{ column }}, ':\d{2}(\.\d+)?$')
            then timezone({{ timezone_column }}, try_cast({{ column }} as timestamp))
        when regexp_matches({{ column }}, ':\d{2}(\.\d+)? ?(Z|[+-]\d{2}(:?\d{2})?)$')
            then try_cast({{ column }} as timestamptz)
    end
{% endmacro %}
