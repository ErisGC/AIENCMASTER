import { validateDto } from "../validation/validate-dto";
import { CreateChurchDto } from "../../modules/churches/dto/create-church.dto";
import { UpdateChurchDto } from "../../modules/churches/dto/update-church.dto";
import { CreateDirectorDto } from "../../modules/churches/dto/create-director.dto";
import { UpdateDirectorDto } from "../../modules/churches/dto/update-director.dto";
import { nombreDeRegistro } from "./nombre-registro";

describe("nombreDeRegistro", () => {
  it("pasa a mayúscula sostenida y quita las tildes", () => {
    expect(nombreDeRegistro("Iglesia Cristiana Getsemaní de Valledupar")).toBe(
      "IGLESIA CRISTIANA GETSEMANI DE VALLEDUPAR",
    );
    expect(nombreDeRegistro("Josué Gutiérrez Güiza")).toBe("JOSUE GUTIERREZ GUIZA");
  });

  it("conserva la eñe, que no es una tilde", () => {
    expect(nombreDeRegistro("Iglesia El Señor de la Viña")).toBe("IGLESIA EL SEÑOR DE LA VIÑA");
    expect(nombreDeRegistro("PEÑA")).toBe("PEÑA");
  });

  it("quita los espacios de más", () => {
    expect(nombreDeRegistro("  iglesia   emaús  ")).toBe("IGLESIA EMAUS");
  });

  it("deja igual un nombre que ya está bien", () => {
    const n = "IGLESIA CRISTIANA EL SHADDAI DE VALLEDUPAR";
    expect(nombreDeRegistro(n)).toBe(n);
  });
});

describe("la API guarda los nombres como en el registro", () => {
  it("al crear y al editar una iglesia", async () => {
    const nueva = await validateDto(CreateChurchDto, { name: "Columna de Verdad", city: "Valledupar" });
    expect(nueva.name).toBe("COLUMNA DE VERDAD");
    expect(nueva.city).toBe("Valledupar");

    const editada = await validateDto(UpdateChurchDto, { name: "Iglesia Emaús" });
    expect(editada.name).toBe("IGLESIA EMAUS");
    const sinNombre = await validateDto(UpdateChurchDto, { city: "La Paz" });
    expect(sinNombre.name).toBeUndefined();
  });

  it("al crear y al editar un directivo", async () => {
    const nuevo = await validateDto(CreateDirectorDto, { displayName: "Obed Ely Gutiérrez Arias", role: "Pastor" });
    expect(nuevo.displayName).toBe("OBED ELY GUTIERREZ ARIAS");
    expect(nuevo.role).toBe("Pastor");

    const editado = await validateDto(UpdateDirectorDto, { displayName: "Esteban Guerra" });
    expect(editado.displayName).toBe("ESTEBAN GUERRA");
  });

  it("un nombre vacío sigue siendo inválido", async () => {
    await expect(validateDto(CreateChurchDto, { name: "   ", city: "Valledupar" })).rejects.toThrow();
  });
});
