create or replace package body pack_webpos
as
    function open_place(
      p_place_id in varchar2,
      p_lockby in varchar2
      )
    return clob
    is
        l_content blob;
        l_clob clob;
        l_varchar VARCHAR2(32767);
        l_start PLS_INTEGER := 1;
        l_buffer PLS_INTEGER := 32767;
        l_lockcnt number;
        l_errm VARCHAR2(32000);
        l_place_name varchar2(1024);
        l_id varchar2(256);
    begin
        BEGIN
            BEGIN
                l_id := to_char(systimestamp, 'yyyymmddhh24missff')||'-'||SYS_GUID();
            
                select name into l_place_name from places where id = replace(p_place_id,'-split','');
                insert into sharedtickets (id, name, content, lockby)
                values (
                    p_place_id
                    , l_place_name
                    , utl_raw.cast_to_raw('{"m_sId":"'||l_id||'","tickettype":0,"m_iTicketId":0,"m_dDate":"'||to_char(sysdate,'dd.mm.yyyy hh24:mi:ss')||'","attributes":{},"m_aLines":[],"m_aLinesSorted":[],"payments":[],"m_info":"'||l_place_name||'"}')
                    , p_lockby
                );
            EXCEPTION WHEN OTHERS THEN
                NULL;
            END;
            
            -- lock place
            update sharedtickets
            set lockby = p_lockby
            where 1=1
                and lockby is null
                and id = p_place_id;
            
            -- check lock
            select count(id)
            into l_lockcnt
            from sharedtickets
                where 1=1
                    and lockby = p_lockby
                    and id = p_place_id;
            
            if l_lockcnt = 1
            then             
            
                SELECT content
                into l_content 
                FROM sharedtickets
                where 1=1
                    and id = p_place_id;
                
                IF l_content is null THEN
                    return null;
                ELSE
                    DBMS_LOB.CREATETEMPORARY(l_clob, TRUE);
        
                    FOR i IN 1..CEIL(DBMS_LOB.GETLENGTH(l_content) / l_buffer)
                    LOOP
                        l_varchar := UTL_RAW.CAST_TO_VARCHAR2(DBMS_LOB.SUBSTR(l_content, l_buffer, l_start));
            
                        DBMS_LOB.WRITEAPPEND(l_clob, LENGTH(l_varchar), l_varchar);
                        l_start := l_start + l_buffer;
                    END LOOP;
                    
                    -- check json content
                    begin
                        apex_json.parse(l_clob, true);
                    EXCEPTION
                        WHEN OTHERS THEN
                            raise_application_error(-20000,'Format Tisch Daten nicht erkannt!');
                    end;
                    
                    
                    return l_clob;
                END IF;
            else
            
                DBMS_LOB.CREATETEMPORARY(l_clob, TRUE);
                select '{"error": true, "errmsg":"Tisch ist blockiert von '||lockby||'"}'
                into l_varchar
                FROM sharedtickets
                where 1=1
                    and id = p_place_id;
                    
                DBMS_LOB.WRITEAPPEND(l_clob, LENGTH(l_varchar), l_varchar);
                return l_clob;
            end if;
        EXCEPTION
            WHEN OTHERS THEN
                l_errm := SQLERRM;

                DBMS_LOB.CREATETEMPORARY(l_clob, TRUE);
                select '{"error": true, "errmsg":"'||l_errm||'"}'
                into l_varchar
                FROM dual;
                    
                DBMS_LOB.WRITEAPPEND(l_clob, LENGTH(l_varchar), l_varchar);
                
                update sharedtickets
                set lockby = null
                where id = p_place_id
                    and lockby = p_lockby;
                
                return l_clob;
        END;
        
    end;
    
    FUNCTION get_ticket_product(
        p_place_id     IN VARCHAR2,
        p_product_id   IN VARCHAR2,
        p_product_code IN VARCHAR2,
        p_amount       IN NUMBER,
        p_lockby       IN VARCHAR2
    ) RETURN CLOB
    IS
        l_clob               CLOB;
        l_errm               VARCHAR2(32000);
        l_error              VARCHAR2(32000);
        l_tax_id             taxes.id%TYPE;
        l_tax_name           taxes.name%TYPE;
        l_tax_category       taxes.category%TYPE;
        l_tax_validfrom      taxes.validfrom%TYPE;
        l_tax_rate           taxes.rate%TYPE;
        l_catorder           products_cat.catorder%TYPE;
        l_unit               products.unit%TYPE;
        l_iscom              products.iscom%TYPE;
        l_category           products.category%TYPE;
        l_product_name       products.name%TYPE;
        l_product_id         products.id%TYPE;
        l_pricesell          products.pricesell%TYPE;
        l_place_name         places.name%TYPE;
        l_ignore_negative    varchar2(16);
        l_product_add        varchar2(256);
    BEGIN
        SELECT t.id,
               t.name,
               t.category,
               t.validfrom,
               t.rate,
               NVL(c.catorder,0) catorder,
               p.unit,
               p.iscom,
               p.category,
               p.name,
               p.id,
               p.pricesell,
               pl.name,
               case when p.attributes is not null then LOWER(EXTRACTVALUE(XMLTYPE(REPLACE(SYS.UTL_RAW.CAST_TO_VARCHAR2(p.attributes),'<!DOCTYPE properties SYSTEM "http://java.sun.com/dtd/properties.dtd">','')),'/properties/entry[@key="ignoreNegativePrice"]')) else 'false' end ignoreNegativePrice,
               case when p.attributes is not null then LOWER(EXTRACTVALUE(XMLTYPE(REPLACE(SYS.UTL_RAW.CAST_TO_VARCHAR2(p.attributes),'<!DOCTYPE properties SYSTEM "http://java.sun.com/dtd/properties.dtd">','')),'/properties/entry[@key="ProductAdd"]')) else null end ProductAdd
          INTO l_tax_id,
               l_tax_name,
               l_tax_category,
               l_tax_validfrom,
               l_tax_rate,
               l_catorder,
               l_unit,
               l_iscom,
               l_category,
               l_product_name,
               l_product_id,
               l_pricesell,
               l_place_name,
               l_ignore_negative,
               l_product_add
          FROM
            products p
            INNER JOIN 
                taxes t
                ON t.category = p.taxcat
            LEFT JOIN 
                products_cat c
                ON c.product = p.id
            INNER JOIN 
                places pl
                ON pl.id = p_place_id
         WHERE 1=1
            and (
                p.id = p_product_id
                or p.code = p_product_code
            )
            ;
    
        APEX_JSON.INITIALIZE_CLOB_OUTPUT;
    
        APEX_JSON.OPEN_OBJECT;
        APEX_JSON.WRITE('m_sTicket', '-');
        APEX_JSON.WRITE('m_iLine', -1);
        APEX_JSON.WRITE('multiply', p_amount);
        APEX_JSON.WRITE('multiplyClone', 0);
        APEX_JSON.WRITE('multiplyCloneValid', TRUE);
        APEX_JSON.WRITE('price', l_pricesell);
    
        APEX_JSON.OPEN_OBJECT('tax');
        APEX_JSON.WRITE('id', l_tax_id);
        APEX_JSON.WRITE('name', l_tax_name);
        APEX_JSON.WRITE('taxcategoryid', l_tax_category);
        APEX_JSON.WRITE(
            'validfrom',
            TO_CHAR(l_tax_validfrom, 'DD.MM.YYYY HH24:MI:SS')
        );
        APEX_JSON.WRITE('rate', l_tax_rate);
        APEX_JSON.WRITE('cascade', FALSE);
        APEX_JSON.CLOSE_OBJECT;
    
        APEX_JSON.OPEN_OBJECT('attributes');
        APEX_JSON.WRITE('product.sort', TO_CHAR(l_catorder, 'FM0000000000'));
        APEX_JSON.WRITE('product.unit', NVL(l_unit, 'x'));
        APEX_JSON.WRITE('product.taxcategoryid', l_tax_category);
        APEX_JSON.WRITE('product.com', case when NVL(l_iscom, 0) = 0 then 'false' else 'true' end);
        APEX_JSON.WRITE('Place', l_place_name);
        APEX_JSON.WRITE('product.categoryid', l_category);
        APEX_JSON.WRITE('product.name', l_product_name);
        APEX_JSON.WRITE('ignoreNegativePrice', l_ignore_negative);
        APEX_JSON.WRITE('ProductAdd', l_product_add);
        APEX_JSON.CLOSE_OBJECT;
    
        APEX_JSON.WRITE('productid', l_product_id);
        APEX_JSON.WRITE('unit', NVL(l_unit, 'x'));
        APEX_JSON.CLOSE_OBJECT;
    
        l_clob := APEX_JSON.GET_CLOB_OUTPUT;
        APEX_JSON.FREE_OUTPUT;
    
        RETURN l_clob;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            APEX_JSON.FREE_OUTPUT;
            DBMS_LOB.CREATETEMPORARY(l_clob, TRUE);
            l_errm := 'Produkt '||NVL(p_product_id,p_product_code)||' nicht gefunden!';
            l_error := '{"error": true, "errmsg":"'||l_errm||'"}';
            DBMS_LOB.WRITEAPPEND(l_clob, LENGTH(l_error), l_error);
            return l_clob;
        WHEN OTHERS THEN
            APEX_JSON.FREE_OUTPUT;
            DBMS_LOB.CREATETEMPORARY(l_clob, TRUE);
            l_errm := SQLERRM;
            l_error := '{"error": true, "errmsg":"'||l_errm||'"}';
            DBMS_LOB.WRITEAPPEND(l_clob, LENGTH(l_error), l_error);
            return l_clob;
    END get_ticket_product;
    
    procedure save_place(
      p_place_id in varchar2,
      p_lockby in varchar2,
      p_place_content in clob,
      p_place_state in varchar2
      )
    as
        l_blob blob;
        l_lockcnt number;
    begin
        select count(id)
        into l_lockcnt
        from sharedtickets
            where 1=1
                and lockby = p_lockby
                and id = p_place_id;
        if l_lockcnt = 0 then
            raise_application_error(-20000,'Tisch ist nicht gesperrt!');
        end if;
        
        
        l_blob := APEX_WEB_SERVICE.CLOBBASE642BLOB (p_clob => p_place_content);
        if l_blob is not null then
            update sharedtickets
            set content = l_blob
                , lockby = 'server'
                , state = p_place_state
            where id = p_place_id
                and lockby = p_lockby;
        else
            raise_application_error(-20000,'Keine Daten zum Speichern gesendet!');
        end if;
    end;



end pack_webpos;