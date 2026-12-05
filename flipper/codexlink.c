#include <furi.h>
#include <furi_hal_bt.h>
#include <storage/storage.h>
#include <gui/gui.h>
#include <bt/bt_service/bt.h>
#include <profiles/serial_profile.h>
#include <notification/notification_messages.h>

typedef struct {
    FuriHalBleProfileBase base;
    BleServiceSerial* serial;
    FuriMessageQueue* events;
} Link;
static const FuriHalBleProfileTemplate profile;
enum {Hello=1, Ping, Exit, Test, Lost};
static uint16_t receive(SerialServiceEvent event, void* ctx) {
    if(event.event==SerialServiceEventTypeDataReceived) {
        uint8_t msg=0;
        if(event.data.size==5 && !memcmp(event.data.buffer,"HELLO",5)) msg=Hello;
        if(event.data.size==4 && !memcmp(event.data.buffer,"PING",4)) msg=Ping;
        furi_message_queue_put(ctx,&msg,0);
    }
    return 486;
}
static FuriHalBleProfileBase* start(void* ctx) {
    Link* l=malloc(sizeof(Link));
    l->base.config=&profile;
    l->events=ctx;
    l->serial=ble_svc_serial_start();
    ble_svc_serial_set_callbacks(l->serial,486,receive,ctx);
    return &l->base;
}
static void stop(FuriHalBleProfileBase* base) {
    ble_svc_serial_stop(((Link*)base)->serial);
    free(base);
}
static void config(GapConfig* c, void* ctx) {
    UNUSED(ctx);
    ble_profile_serial->get_gap_config(c,NULL);
    // Match the firmware's compact advertising format. GATT stays serial.
    c->adv_service.UUID_Type=1;
    c->adv_service.Service_UUID_16=0xC0D3;
    c->mfg_data_len=0;
    c->mac_address[2]^=0x41;
    c->adv_name[0]=0x09;
    strlcpy(c->adv_name+1,"CDXLINK",sizeof(c->adv_name)-1);
}
static const FuriHalBleProfileTemplate profile={start,stop,config};
static void draw(Canvas* c,void* ctx) {
    uint8_t state=*(volatile uint8_t*)ctx;
    canvas_clear(c);
    canvas_set_font(c,FontPrimary);
    canvas_draw_str(c,3,11,"CodexLink  v3");
    canvas_draw_line(c,2,15,125,15);
    canvas_draw_str(c,3,31,state==Hello?"Mac connected":state==Ping?"Ping received":state==Test?"Test sent":state==Exit?"Bluetooth error":"Waiting for Mac");
    canvas_set_font(c,FontSecondary);
    canvas_draw_str(c,3,45,state==Exit?"Restart app":state?"OK: Send test":"CDXLINK / C0D3");
    canvas_draw_str(c,3,60,"BLE test       Back: Exit");
}
static void input(InputEvent* e,void* ctx) {
    if(e->type!=InputTypeShort) return;
    uint8_t msg=e->key==InputKeyBack?Exit:Test;
    if(e->key==InputKeyBack || e->key==InputKeyOk) furi_message_queue_put(ctx,&msg,0);
}
static void changed(BtStatus status,void* ctx) {
    uint8_t msg=Lost;
    if(status!=BtStatusConnected) furi_message_queue_put(ctx,&msg,0);
}
int32_t codexlink_main(void* arg) {
    UNUSED(arg);
    FuriMessageQueue* q=furi_message_queue_alloc(16,1);
    Bt* bt=furi_record_open(RECORD_BT);
    Gui* gui=furi_record_open(RECORD_GUI);
    NotificationApp* n=furi_record_open(RECORD_NOTIFICATION);
    ViewPort* v=view_port_alloc();
    volatile uint8_t state=0;
    view_port_draw_callback_set(v,draw,(void*)&state);
    view_port_input_callback_set(v,input,q);
    gui_add_view_port(gui,v,GuiLayerFullscreen);
    bt_disconnect(bt);
    furi_delay_ms(200);
    bt_keys_storage_set_storage_path(bt,APP_DATA_PATH("keys"));
    Link* l=(Link*)bt_profile_start(bt,&profile,q);
    if(l) {
        bt_set_status_changed_callback(bt,changed,q);
        furi_hal_bt_start_advertising();
    } else state=Exit;
    view_port_update(v);
    uint8_t msg;
    while(furi_message_queue_get(q,&msg,FuriWaitForever)==FuriStatusOk && msg!=Exit) {
        if(!l) continue;
        if(msg==Lost) state=0;
        if(msg==Hello || msg==Ping || !msg) ble_svc_serial_notify_buffer_is_empty(l->serial);
        if(msg==Hello || msg==Ping || (msg==Test && state)) {
            const char* reply=msg==Hello?"READY":msg==Ping?"PONG":"TEST";
            ble_svc_serial_update_tx(l->serial,(uint8_t*)reply,strlen(reply));
            state=msg;
            if(msg==Ping) notification_message(n,&sequence_success);
        }
        view_port_update(v);
    }
    bt_set_status_changed_callback(bt,NULL,NULL);
    bt_disconnect(bt);
    furi_delay_ms(200);
    bt_keys_storage_set_default_path(bt);
    furi_check(bt_profile_restore_default(bt));
    gui_remove_view_port(gui,v);
    view_port_free(v);
    furi_message_queue_free(q);
    furi_record_close(RECORD_NOTIFICATION);
    furi_record_close(RECORD_GUI);
    furi_record_close(RECORD_BT);
    return 0;
}
