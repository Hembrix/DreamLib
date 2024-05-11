import { TypeOfWorkNames } from "../../constants/enums.types";

export interface Title{
  imagetitle: string;
  title: string;
  titleSlug: string;
  type_of_work: TypeOfWorkNames;
}
  
  
  export interface Titles {
    titles:Title[];
  }
  