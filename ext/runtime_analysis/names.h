#ifndef RA_NAMES_H
#define RA_NAMES_H

#include <ruby.h>
#include <stdint.h>

/* The names a stream's segment has defined, by the object each is the name of: a class for its
 * instances, a class or module passed as a value, a keyword's symbol. The wrapper reads an argument's
 * class id from here, where the Ruby path builds the name and looks it up as a string.
 *
 * A key is an object's address, so the object must stay where it is and stay alive for as long as
 * any table holds it. ra_keep sees to both, and a table only stores what it kept. */
#define RA_NAME_SLOTS 2048   /* a power of two: the table is indexed by masking */
#define RA_NAME_PROBES 8

typedef struct {
  VALUE   key;   /* 0 marks an empty entry */
  int64_t id;
} ra_name;

int64_t ra_names_find(const ra_name *names, VALUE key);   /* -1 when the key is not there */
void    ra_names_store(ra_name *names, VALUE key, int64_t id);

int  ra_keep(VALUE object);   /* 0 when no more can be kept, and the name is then not stored */
void ra_keep_none(void);      /* every table must be emptied with it */
void Init_ra_names(void);

#endif
