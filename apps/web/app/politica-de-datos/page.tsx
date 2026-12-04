import type { Metadata } from 'next';
import Link from 'next/link';

import styles from './page.module.css';

export const metadata: Metadata = {
  title: 'Política de tratamiento de datos — AIENC',
  description:
    'Cómo trata la AIENC los datos personales en su portal y en la aplicación de administradores, y cómo ejercer los derechos de la Ley 1581 de 2012.',
};

const CORREO = 'aienc.iglesias@gmail.com';

/**
 * Política de tratamiento de datos personales (Ley 1581 de 2012 y Decreto
 * 1377 de 2013). Describe lo que el sistema recoge de verdad: si se agrega un
 * formulario o un dato nuevo, hay que contarlo aquí.
 */
export default function PoliticaDeDatosPage() {
  return (
    <main className={styles.container}>
      <header className={styles.header} data-reveal>
        <h1 className={styles.title}>Política de tratamiento de datos personales</h1>
        <p className={styles.subtitle}>
          Qué datos se recogen en este portal y en la aplicación de
          administradores, para qué se usan y cómo puede ejercer sus derechos,
          según la Ley 1581 de 2012 y el Decreto 1377 de 2013.
        </p>
      </header>

      <section className={styles.card}>
        <h2>Responsable del tratamiento</h2>
        <p>
          <strong>
            Iglesia Asociación de Iglesias Evangélicas del Norte de Colombia –
            AIENC
          </strong>
          , NIT 900.418.642-9. Sede administrativa: Calle 6D # 19-60, barrio Los
          Músicos, Valledupar, Cesar. Correo oficial:{' '}
          <a href={`mailto:${CORREO}`}>{CORREO}</a>. Teléfono: 300 802 5144.
        </p>
      </section>

      <section className={styles.card}>
        <h2>Qué datos tratamos y para qué</h2>

        <h3>Quienes visitan el portal</h3>
        <ul>
          <li>
            <strong>Estadísticas de visitas.</strong> Cuántas veces se abre cada
            página y se descarga cada archivo, con un identificador al azar
            guardado en el navegador que no permite saber quién es la persona.
            Sirve para saber qué se consulta y mejorar el portal.
          </li>
          <li>
            <strong>Zona aproximada, solo con su autorización.</strong> El
            navegador la redondea a unos 10 km antes de enviarla y se guarda
            únicamente cuántas personas hubo en cada zona por día, nunca la
            ubicación exacta, el nombre ni la dirección. Sirve para saber en qué
            ciudades se sigue el portal y a dónde llegan los anuncios; por eso
            se pide al abrirlos, pero no es obligatoria: con «Ver sin compartir»
            se puede leer todo el portal, anuncios incluidos.
          </li>
          <li>
            <strong>Mensajes de soporte.</strong> El nombre que la persona
            escribe, sus mensajes y las fotos que adjunte, para poder
            responderle.
          </li>
        </ul>

        <h3>Administradores</h3>
        <ul>
          <li>
            Usuario, nombre y contraseña (guardada cifrada: nadie puede leerla),
            los equipos con los que ingresa (nombre, navegador y última
            dirección IP) y el registro de lo que hace en el panel. Sirve para
            dar un acceso seguro y saber quién hizo cada cambio.
          </li>
          <li>
            Los informes de asistencia y sus documentos solo los ven la cuenta
            principal y quien los sube.
          </li>
        </ul>

        <h3>Directivos de cada iglesia</h3>
        <ul>
          <li>
            Nombre y cargo y, si lo autorizan, teléfono, correo y foto. Se
            publican en la ficha de su iglesia para que la comunidad pueda
            comunicarse con ellos.
          </li>
        </ul>

        <h3 id="area-de-miembros">Área de miembros</h3>
        <ul>
          <li>
            Se entra solo por invitación personal de la Secretaría General, a
            partir de la lista de miembros activos que envía cada iglesia. Al
            aceptarla, la persona crea su contraseña y autoriza el tratamiento
            de sus datos; queda constancia de la fecha y del texto que aceptó.
            Por ahora solo entran mayores de 18 años.
          </li>
          <li>
            Se piden solo el nombre, el correo y la iglesia y, si la persona
            quiere, su teléfono. No se piden cédula, dirección ni datos de
            salud. Sirven para dar acceso al área y a sus contenidos.
          </li>
          <li>
            El directorio es voluntario: por defecto no se muestra nada, y cada
            miembro elige si aparece y qué datos suyos ven los demás.
          </li>
          <li>
            Para corregir o borrar sus datos, o cambiar el correo de la cuenta,
            escriba al correo oficial; la Secretaría lo verifica con la iglesia
            antes de hacerlo.
          </li>
          <li>
            Si la persona se retira o su iglesia deja de pertenecer a la AIENC,
            la cuenta se desactiva. Desactivarla no borra lo que haya publicado;
            la Junta decide qué se conserva.
          </li>
          <li>
            Los comentarios y mensajes del área no son un canal formal: las
            solicitudes formales se envían al correo oficial.
          </li>
        </ul>
      </section>

      <section className={styles.card}>
        <h2>Datos sensibles, fotos y direcciones</h2>
        <p>
          Como la AIENC es una organización religiosa, saber que alguien
          pertenece a ella o a una de sus iglesias puede revelar sus
          convicciones religiosas, que la ley considera un dato sensible. Por
          eso nadie está obligado a entregar datos sensibles, y:
        </p>
        <ul>
          <li>Los datos de los directivos se publican solo con su autorización.</li>
          <li>
            Las fotos donde aparecen personas se publican solo con su
            autorización y, si aparecen menores de edad, con la de sus padres o
            acudientes.
          </li>
          <li>La dirección de una iglesia se publica solo con el acuerdo de esa iglesia.</li>
        </ul>
      </section>

      <section className={styles.card} id="estadisticas">
        <h2>Estadísticas y cookies</h2>
        <p>El portal guarda en el navegador de quien lo visita:</p>
        <ul>
          <li>Un identificador al azar para contar personas distintas al día.</li>
          <li>La preferencia de tema claro u oscuro.</li>
          <li>La respuesta sobre compartir la zona, para no preguntar de más.</li>
          <li>
            Una cookie que evita preguntar por la zona en cada anuncio: guarda
            la hora en que se compartió (dura dos días) o que se eligió «Ver
            sin compartir» (se borra al cerrar el navegador).
          </li>
        </ul>
        <p>
          El panel de administración usa cookies de sesión para mantener la
          sesión abierta. No usamos cookies de publicidad ni de redes sociales,
          y nada de esto se comparte con terceros. Para poner nombre a cada zona
          del mapa de estadísticas se consulta el servicio de OpenStreetMap con
          el centro de la zona, nunca con datos de la persona.
        </p>
        <p>
          Puede retirar la autorización de la zona cuando quiera bloqueando la
          ubicación para este sitio en su navegador: desde ese momento no se
          envía nada más.
        </p>
      </section>

      <section className={styles.card}>
        <h2>Dónde se guardan</h2>
        <p>
          En servicios de alojamiento en la nube (base de datos, sitio y
          archivos) que pueden estar fuera de Colombia, con conexiones cifradas
          y acceso restringido a los administradores autorizados. Se conservan
          mientras sean necesarios para las finalidades descritas o mientras la
          ley lo exija.
        </p>
      </section>

      <section className={styles.card}>
        <h2>Sus derechos</h2>
        <p>Como titular de los datos, usted puede:</p>
        <ul>
          <li>Conocer, actualizar y rectificar sus datos.</li>
          <li>Pedir prueba de la autorización que dio.</li>
          <li>Saber qué uso se les ha dado.</li>
          <li>
            Revocar la autorización o pedir que se supriman, cuando no haya un
            deber legal o contractual de conservarlos.
          </li>
          <li>Acceder a ellos gratis.</li>
          <li>
            Presentar quejas ante la Superintendencia de Industria y Comercio,
            después de haber hecho la consulta o el reclamo ante la AIENC.
          </li>
        </ul>

        <h3>Cómo ejercerlos</h3>
        <p>
          Escriba a <a href={`mailto:${CORREO}`}>{CORREO}</a> con su nombre, su
          número de identificación, lo que pide y cómo quiere recibir la
          respuesta. Las consultas se responden en un máximo de 10 días hábiles
          (prorrogables 5 más, avisando el motivo) y los reclamos en un máximo
          de 15 días hábiles (prorrogables 8 más). Si al reclamo le falta
          información, se le pedirá completarla dentro de los 5 días siguientes;
          si pasan dos meses sin que la envíe, se entiende que desistió.
        </p>
        <p>
          Las solicitudes formales se tramitan únicamente por el correo oficial;
          vea los <Link href="/quienes-somos#canales-oficiales">canales oficiales</Link>.
        </p>
      </section>

      <section className={styles.card}>
        <h2>Vigencia</h2>
        <p className={styles.vigencia}>
          Esta política rige desde el 30 de noviembre de 2026. Se actualizó el
          4 de diciembre de 2026: la zona aproximada dejó de ser necesaria para
          ver los anuncios. Los cambios importantes se publicarán en esta misma
          página.
        </p>
      </section>
    </main>
  );
}
