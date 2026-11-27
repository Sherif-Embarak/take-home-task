{#- The order statuses we accept (D14), from the accepted_statuses var in dbt_project.yml.
    Used by staging to hold back anything else. The mart tests use the same var. -#}
{% macro accepted_statuses() %}
    ('{{ var("accepted_statuses") | join("', '") }}')
{% endmacro %}
