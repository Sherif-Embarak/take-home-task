{#- The order statuses we accept (D14). Anything else is held back. -#}
{% macro accepted_statuses() %}
    ('created', 'reserved', 'paid', 'delivered', 'cancelled')
{% endmacro %}
