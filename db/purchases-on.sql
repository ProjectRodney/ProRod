-- Shows the real purchase buttons (see db/2026-12-04-purchases-switch.sql). Only phone apps built with purchases show
-- them; everything else is unchanged. The last line shows what is set.
-- Before the public release, read docs/payments-setup.md, « The day payments become real »: this script is one step of it.
insert into private.app_settings(key,value) values('purchases','true') on conflict (key) do update set value='true';
select 'Purchase buttons: '||case when private.purchases_on() then 'ON' else 'OFF' end
    ||' · simulation: '||case when (private.setting('simulation'))::boolean then 'ON (free simulated pass still offered outside the phone app)' else 'OFF' end as result;
