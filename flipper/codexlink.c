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
enum {Hello=1, Ping, Exit, Test, Lost, Status, Fragment, Clear, Key};
typedef struct { uint8_t kind; uint8_t state; uint16_t elapsed; uint8_t bytes[20]; } Event;
typedef struct {
    FuriMutex* lock;
    bool connected;
    uint8_t state;
    uint16_t elapsed;
    uint32_t last;
    uint8_t frame;
    uint32_t request, assembling, expires, held;
    uint8_t next, total, kind, choices, choice, page;
    bool stale;
    char incoming[921], body[921];
} Screen;
static uint16_t receive(SerialServiceEvent event, void* ctx) {
    if(event.event==SerialServiceEventTypeDataReceived) {
        Event msg={0};
        if(event.data.size==5 && !memcmp(event.data.buffer,"HELLO",5)) msg.kind=Hello;
        if(event.data.size==4 && !memcmp(event.data.buffer,"PING",4)) msg.kind=Ping;
        if(event.data.size==6 && event.data.buffer[0]==0x43 && event.data.buffer[1]==1 && event.data.buffer[2]<=8) {
            msg.kind=Status; msg.state=event.data.buffer[2];
            msg.elapsed=event.data.buffer[3] | (event.data.buffer[4]<<8);
        }
        if(event.data.size==20 && event.data.buffer[0]==0x44 && event.data.buffer[1]==1) {
            msg.kind=Fragment; memcpy(msg.bytes,event.data.buffer,20);
        }
        if(event.data.size==2 && event.data.buffer[0]==0x45 && event.data.buffer[1]==1) msg.kind=Clear;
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
    Screen* screen=ctx;
    furi_mutex_acquire(screen->lock,FuriWaitForever);
    bool linked=screen->connected;
    uint8_t state=screen->state, frame=screen->frame;
    uint16_t elapsed=screen->elapsed;
    bool stale=screen->stale;
    furi_mutex_release(screen->lock);
    const char* names[]={"Idle","Thinking","Reading","Editing","Running command","Input needed","Completed","Failed","Session offline"};
    canvas_clear(c);
    furi_mutex_acquire(screen->lock,FuriWaitForever);
    if(screen->request && linked) {
        char heading[32];
        snprintf(heading,sizeof(heading),"%s  %u/%u",screen->kind==1?"Approval":"Question",screen->page+1,(unsigned)((strlen(screen->body)+59)/60));
        canvas_set_font(c,FontSecondary);
        canvas_draw_str(c,2,9,heading);
        canvas_draw_line(c,2,12,125,12);
        for(uint8_t row=0;row<3;row++) {
            char line[21]={0};
            size_t offset=screen->page*60+row*20;
            if(offset<strlen(screen->body)) strlcpy(line,screen->body+offset,sizeof(line));
            canvas_draw_str(c,2,23+row*10,line);
        }
        char footer[40];
        snprintf(footer,sizeof(footer),"%u ^v  Hold > send OK page",screen->choice+1);
        canvas_draw_str(c,2,61,footer);
        if(screen->held) canvas_draw_box(c,2,48,(furi_get_tick()-screen->held)*120/furi_ms_to_ticks(1000)>120?120:(furi_get_tick()-screen->held)*120/furi_ms_to_ticks(1000),2);
        furi_mutex_release(screen->lock);
        return;
    }
    furi_mutex_release(screen->lock);
    canvas_set_font(c,FontSecondary);
    canvas_draw_str(c,3,9,"CodexLink");
    canvas_draw_str_aligned(c,125,9,AlignRight,AlignBottom,linked?"BLE":"OFFLINE");
    canvas_draw_line(c,2,13,125,13);
    canvas_set_font(c,FontPrimary);
    canvas_draw_str(c,3,29,linked?names[state]:"Connection lost");
    canvas_set_font(c,FontSecondary);
    canvas_draw_str(c,3,42,!linked?"Open app; reconnect Mac":state==5?(stale?"Expired: use Mac":"Review request on Mac"):state==8?"Restart ./codexlink":state==4?"Executing tool":state==3?"Applying changes":"Codex session");
    char timer[24];
    snprintf(timer,sizeof(timer),"%02u:%02u",elapsed/60,elapsed%60);
    canvas_draw_str(c,3,59,timer);
    canvas_draw_str_aligned(c,125,59,AlignRight,AlignBottom,"Back: Exit");
    if(linked && state>0 && state<5) {
        for(uint8_t i=0;i<4;i++) {
            if(i==frame%4) canvas_draw_box(c,92+i*7,22,4,4);
            else canvas_draw_frame(c,92+i*7,22,4,4);
        }
    }
}
static void input(InputEvent* e,void* ctx) {
    Event msg={.kind=Key,.state=e->key,.elapsed=e->type};
    if(e->key==InputKeyBack && e->type==InputTypeLong) msg.kind=Exit;
    furi_message_queue_put(ctx,&msg,0);
}
static void changed(BtStatus status,void* ctx) {
    Event msg={.kind=Lost};
    if(status!=BtStatusConnected) furi_message_queue_put(ctx,&msg,0);
}
int32_t codexlink_main(void* arg) {
    UNUSED(arg);
    FuriMessageQueue* q=furi_message_queue_alloc(16,sizeof(Event));
    Bt* bt=furi_record_open(RECORD_BT);
    Gui* gui=furi_record_open(RECORD_GUI);
    NotificationApp* n=furi_record_open(RECORD_NOTIFICATION);
    ViewPort* v=view_port_alloc();
    Screen* screen=calloc(1,sizeof(Screen));
    screen->lock=furi_mutex_alloc(FuriMutexTypeNormal);
    view_port_draw_callback_set(v,draw,screen);
    view_port_input_callback_set(v,input,q);
    gui_add_view_port(gui,v,GuiLayerFullscreen);
    bt_disconnect(bt);
    furi_delay_ms(200);
    bt_keys_storage_set_storage_path(bt,APP_DATA_PATH("keys"));
    Link* l=(Link*)bt_profile_start(bt,&profile,q);
    if(l) {
        bt_set_status_changed_callback(bt,changed,q);
        furi_hal_bt_start_advertising();
    } else screen->state=8;
    view_port_update(v);
    Event event;
    while(true) {
        bool got=furi_message_queue_get(q,&event,250)==FuriStatusOk;
        if(got && event.kind==Exit) break;
        furi_mutex_acquire(screen->lock,FuriWaitForever);
        screen->frame++;
        if(screen->connected && furi_get_tick()-screen->last>furi_ms_to_ticks(5000)) { screen->connected=false; screen->request=0; screen->held=0; }
        if(screen->request && (int32_t)(furi_get_tick()-screen->expires)>=0) { screen->request=0; screen->held=0; screen->state=5; screen->stale=true; }
        if(l && screen->request && screen->connected && screen->held && furi_get_tick()-screen->held>=furi_ms_to_ticks(1000)) {
            uint32_t id=screen->request;
            uint8_t reply[]={0x52,id&255,(id>>8)&255,(id>>16)&255,id>>24,screen->choice};
            ble_svc_serial_update_tx(l->serial,reply,sizeof(reply));
            screen->request=0; screen->held=0;
        }
        if(got && l) {
            uint8_t msg=event.kind;
            if(msg==Lost) { screen->connected=false; screen->request=0; screen->assembling=0; screen->held=0; }
            if(msg==Clear) { if(screen->request) screen->stale=true; screen->request=0; screen->assembling=0; screen->held=0; }
            if(msg==Fragment) {
                if(screen->connected) screen->last=furi_get_tick();
                const uint8_t* b=event.bytes;
                uint32_t id=(uint32_t)b[2]|((uint32_t)b[3]<<8)|((uint32_t)b[4]<<16)|((uint32_t)b[5]<<24);
                if(b[6]==0 && id && b[7]>0 && b[7]<=92 && (b[8]>>4)>=1 && (b[8]>>4)<=2 && (b[8]&15)>0 && (b[8]&15)<=4 && b[9]>0 && b[9]<=120) {
                    screen->assembling=id; screen->next=0; screen->total=b[7];
                    screen->request=0; screen->held=0; screen->page=0; screen->choice=0;
                    screen->kind=b[8]>>4; screen->choices=b[8]&15;
                    screen->expires=furi_get_tick()+furi_ms_to_ticks(b[9]*1000);
                    memset(screen->incoming,0,sizeof(screen->incoming));
                }
                if(screen->assembling && screen->assembling==id && screen->next<screen->total && screen->total<=92 && b[6]==screen->next && b[7]==screen->total) {
                    memcpy(screen->incoming+screen->next*10,b+10,10);
                    screen->next++;
                    if(screen->next==screen->total) {
                        // Render fixed-width pages; normalize line breaks without truncating details.
                        strlcpy(screen->body,screen->incoming,sizeof(screen->body));
                        for(size_t i=0;i<strlen(screen->body);i++) if(screen->body[i]=='\n') screen->body[i]=' ';
                        screen->request=id; screen->assembling=0; screen->stale=false;
                        notification_message(n,&sequence_single_vibro);
                    }
                } else screen->assembling=0;
            }
            if(msg==Key) {
                if(event.state==InputKeyRight && event.elapsed==InputTypePress && screen->request) screen->held=furi_get_tick();
                if(event.state==InputKeyRight && event.elapsed==InputTypeRelease) screen->held=0;
                if(event.elapsed==InputTypeShort) {
                    screen->held=0;
                    if(screen->request) {
                        if(event.state==InputKeyUp) screen->choice=(screen->choice+screen->choices-1)%screen->choices;
                        if(event.state==InputKeyDown) screen->choice=(screen->choice+1)%screen->choices;
                        if(event.state==InputKeyOk) screen->page=(screen->page+1)%((strlen(screen->body)+59)/60);
                        if(event.state==InputKeyLeft && screen->kind==1) {
                            uint32_t id=screen->request;
                            uint8_t reply[]={0x52,id&255,(id>>8)&255,(id>>16)&255,id>>24,1};
                            ble_svc_serial_update_tx(l->serial,reply,sizeof(reply));
                            screen->request=0;
                        }
                    } else if(event.state==InputKeyBack) { furi_mutex_release(screen->lock); break; }
                }
            }
            if(msg==Hello || msg==Ping || msg==Status || msg==Fragment || msg==Clear || !msg) ble_svc_serial_notify_buffer_is_empty(l->serial);
            if(msg==Hello || msg==Ping || (msg==Test && screen->connected)) {
                const char* reply=msg==Hello?"READY":msg==Ping?"PONG":"TEST";
                ble_svc_serial_update_tx(l->serial,(uint8_t*)reply,strlen(reply));
                screen->connected=true; screen->last=furi_get_tick();
            }
            if(msg==Status) {
                bool alert=screen->state!=event.state;
                screen->connected=true; screen->last=furi_get_tick();
                screen->state=event.state; screen->elapsed=event.elapsed;
                if(alert && (event.state==5 || event.state==6)) notification_message(n,&sequence_single_vibro);
            }
        }
        furi_mutex_release(screen->lock);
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
    furi_mutex_free(screen->lock);
    free(screen);
    furi_record_close(RECORD_NOTIFICATION);
    furi_record_close(RECORD_GUI);
    furi_record_close(RECORD_BT);
    return 0;
}
